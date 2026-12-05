"""Meaning fingerprints (embeddings) with a small ONNX model that runs on the laptop's CPU, fully offline."""
import json, os, threading
import numpy as np


class Embedder:
    def __init__(self, model_dir, threads=2):
        import onnxruntime as ort
        from tokenizers import Tokenizer
        meta_path = os.path.join(model_dir, 'model.json')
        self.meta = json.load(open(meta_path, encoding='utf-8')) if os.path.exists(meta_path) else {}
        self.pooling = self.meta.get('pooling', 'mean')
        self.query_prefix = self.meta.get('query_prefix', '')
        self.max_len = int(self.meta.get('max_tokens', 256))
        self.name = self.meta.get('name', os.path.basename(model_dir))
        self.tok = Tokenizer.from_file(os.path.join(model_dir, 'tokenizer.json'))
        self.tok.enable_truncation(self.max_len)
        so = ort.SessionOptions()
        so.intra_op_num_threads = threads
        so.inter_op_num_threads = 1
        so.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
        so.enable_cpu_mem_arena = False   # every batch has a different length: a memory pool only grows (measured)
        so.enable_mem_pattern = False
        self.sess = ort.InferenceSession(os.path.join(model_dir, 'model.onnx'), so, providers=['CPUExecutionProvider'])
        self.inputs = {i.name for i in self.sess.get_inputs()}
        self.dim = None
        self.lock = threading.Lock()   # tokenizer padding settings are shared

    def _run(self, texts):
        with self.lock:
            self.tok.enable_padding(pad_id=0, pad_token='[PAD]')
            enc = self.tok.encode_batch(texts)
        ids = np.array([e.ids for e in enc], dtype=np.int64)
        mask = np.array([e.attention_mask for e in enc], dtype=np.int64)
        feed = {'input_ids': ids, 'attention_mask': mask}
        if 'token_type_ids' in self.inputs:
            feed['token_type_ids'] = np.zeros_like(ids)
        out = self.sess.run(None, feed)[0]                      # (batch, tokens, dim)
        if self.pooling == 'cls':
            v = out[:, 0, :]
        else:
            m = mask[..., None].astype(np.float32)
            v = (out * m).sum(1) / np.clip(m.sum(1), 1e-9, None)
        v = v / np.clip(np.linalg.norm(v, axis=1, keepdims=True), 1e-9, None)
        self.dim = v.shape[1]
        return v.astype(np.float32)

    def passages(self, texts, batch=8):
        # similar lengths together = less padding = faster
        order = sorted(range(len(texts)), key=lambda i: len(texts[i]))
        res = [None] * len(texts)
        for s in range(0, len(order), batch):
            idx = order[s:s + batch]
            vs = self._run([texts[i] for i in idx])
            for i, v in zip(idx, vs):
                res[i] = v
        return np.vstack(res) if res else np.zeros((0, self.dim or 384), np.float32)

    def query(self, text):
        return self._run([self.query_prefix + text])[0]


def chunk_text(name, text, words_per_chunk=110, max_chunks=24):
    """The file name plus the text, cut into overlapping word windows. Only the first ~2,600 words get
    meaning fingerprints; the words-inside search still covers the whole text."""
    title = os.path.splitext(name)[0].replace('_', ' ')
    words = text.split()
    if not words:
        return [title]
    out, step = [], words_per_chunk - 15
    for start in range(0, len(words), step):
        part = ' '.join(words[start:start + words_per_chunk])
        out.append((title + '. ' + part) if start == 0 else part)
        if len(out) >= max_chunks or start + words_per_chunk >= len(words):
            break
    return out
