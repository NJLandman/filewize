"""Duplicates. Exact: same size and same content fingerprint (BLAKE2b over the whole file).
Near: meaning fingerprints very close AND most word sequences shared (checked on the actual text).

Near-match thresholds (current):
  NEAR_VEC     0.92  — candidate pairs from meaning fingerprints (was 0.90)
  NEAR_JACCARD 0.60  — confirm when 3-word sequences overlap this much
  NEAR_CONTAIN 0.80  — or the smaller document is mostly inside the bigger one

Name rule (in addition to thresholds):
  If both basenames look like a numbered document family (Invoice/INV/Quote/…)
  and the numbers differ, they are NOT near-duplicates — even at 98% meaning
  overlap. Same number (e.g. Invoice 173 vs Invoice 173 final) can still match.
  Exact hash duplicates are unchanged by this rule.
"""
import os, re, threading, time
from collections import OrderedDict
import numpy as np
from . import extract

NEAR_VEC = 0.92          # candidates: documents whose meaning fingerprints are this close (was 0.90)
NEAR_JACCARD = 0.60      # confirmed when 3-word sequences overlap this much ...
NEAR_CONTAIN = 0.80      # ... or the smaller one is mostly inside the bigger one
MIN_WORDS = 15
MAX_CANDIDATES = 50000   # closest pairs actually compared word by word (memory stays small even for look-alike files)
SHINGLE_CACHE = 512      # documents whose word fingerprints are kept in memory at once

# Numbered document families: Invoice 173, INV-187, Tax Invoice 42, Quote #9, Statement 12, …
# Synonyms collapse so "Invoice" and "INV" are the same family.
_SERIES_LABEL = (
    r'(?:tax\s+)?invoice|inv|quote|quotation|statement|receipt|'
    r'credit\s*note|debit\s*note|pro[\s\-]?forma|estimate|'
    r'purchase\s*order|\bpo\b'
)
_SERIES_RE = re.compile(
    r'(?i)\b(' + _SERIES_LABEL + r')[\s\-#_./]*(\d{1,8})\b'
)
_FAMILY_ALIASES = {
    'taxinvoice': 'invoice',
    'invoice': 'invoice',
    'inv': 'invoice',
    'quote': 'quote',
    'quotation': 'quote',
    'statement': 'statement',
    'receipt': 'receipt',
    'creditnote': 'creditnote',
    'debitnote': 'debitnote',
    'proforma': 'proforma',
    'pro-forma': 'proforma',
    'estimate': 'estimate',
    'purchaseorder': 'po',
    'po': 'po',
}


def series_id(name):
    """If the basename looks like Invoice/INV/Quote + a number, return (family, number); else None.

    Examples: 'Invoice 173.pdf' -> ('invoice', 173); 'INV-187 (1).pdf' -> ('invoice', 187).
    """
    stem = os.path.splitext(os.path.basename(name or ''))[0]
    m = _SERIES_RE.search(stem)
    if not m:
        return None
    raw = re.sub(r'[\s\-]+', '', m.group(1).lower())
    family = _FAMILY_ALIASES.get(raw, raw)
    return family, int(m.group(2))


def different_numbered_docs(name_a, name_b):
    """True when both names are the same document family with different numbers.

    Invoice 173 vs Invoice 187 -> True (must not be near-duplicates).
    Invoice 173 vs Invoice 173 final -> False (same number; near-match still allowed).
    draft.md vs final.md -> False (no series numbers).
    """
    a, b = series_id(name_a), series_id(name_b)
    if not a or not b:
        return False
    return a[0] == b[0] and a[1] != b[1]


def shingles(text, n=3, cap=30000):
    """3-word sequences as a sorted array of 64-bit hashes (about 8 bytes each instead of ~80 for a string)."""
    w = [x.lower() for x in extract.WORD_RE.findall(text)][:cap]
    if len(w) < n:
        return np.zeros(0, np.uint64)
    h = [hash((w[i], w[i + 1], w[i + 2])) & 0xFFFFFFFFFFFFFFFF for i in range(len(w) - n + 1)]
    return np.unique(np.array(h, np.uint64))


def pair_key(a, b):
    a, b = sorted([a.lower(), b.lower()])
    return 'n:' + a + '|' + b


class DupeFinder:
    def __init__(self, engine):
        self.engine = engine
        self.lock = threading.Lock()
        self.result = None
        self.state = 'idle'
        self.dirty = True
        self.thread = None

    def invalidate(self):
        self.dirty = True

    def get(self, start=True):
        """-> {'state': 'working'|'ready', ...}. Starts a background check when the index changed."""
        with self.lock:
            if (self.dirty or self.result is None) and start and self.state != 'working':
                self.state = 'working'; self.dirty = False
                self.thread = threading.Thread(target=self._run, daemon=True); self.thread.start()
            out = dict(self.result or {'exact': [], 'near': []})
            out['state'] = self.state
            return out

    def _run(self):
        t0 = time.time()
        try:
            res = find(self.engine)
            res['seconds'] = round(time.time() - t0, 2)
            with self.lock:
                self.result = res
        except Exception as ex:
            self.engine.log('dupes: %r' % ex)
        finally:
            with self.lock:
                self.state = 'ready'


def _file(r):
    return {'id': r['id'], 'path': r['path'], 'name': r['name'], 'dir': r['dir'], 'ext': r['ext'], 'kind': r['kind'],
            'size': r['size'], 'mtime': r['mtime'], 'summary': r['summary'], 'words': r['words']}


def find(engine):
    c = engine.db.conn()
    kept = {r[0] for r in c.execute('SELECT key FROM keep_both')}
    exact = []
    for g in c.execute("SELECT hash, COUNT(*) n FROM files WHERE hash_state=1 AND hash IS NOT NULL GROUP BY hash HAVING n>1"):
        if 'x:' + g['hash'] in kept:
            continue
        files = [_file(r) for r in c.execute('SELECT * FROM files WHERE hash=? ORDER BY mtime', (g['hash'],))]
        # Same path twice (duplicate index rows) is not two copies; keep one entry per path.
        seen, uniq = set(), []
        for f in files:
            key = f['path'].lower()
            if key in seen:
                continue
            if os.path.exists(f['path']):
                seen.add(key); uniq.append(f)
        files = uniq
        if len(files) > 1:
            exact.append({'key': 'x:' + g['hash'], 'files': files, 'size': files[0]['size'], 'wasted': files[0]['size'] * (len(files) - 1)})
    exact.sort(key=lambda g: -g['wasted'])
    exact = exact[:300]

    rows = c.execute('SELECT * FROM files WHERE docvec IS NOT NULL AND words>=?', (MIN_WORDS,)).fetchall()
    near = []
    if len(rows) > 1:
        M = np.vstack([np.frombuffer(r['docvec'], np.float16) for r in rows]).astype(np.float32)
        n = len(rows); top_s = np.zeros(0, np.float32); top_i = np.zeros(0, np.int32); top_j = np.zeros(0, np.int32)
        for s0 in range(0, n, 512):
            S = M[s0:s0 + 512] @ M.T
            ii, jj = np.nonzero(S >= NEAR_VEC)
            keep = (ii + s0) < jj
            ii, jj = ii[keep], jj[keep]
            top_s = np.concatenate([top_s, S[ii, jj].astype(np.float32)]); top_i = np.concatenate([top_i, (ii + s0).astype(np.int32)]); top_j = np.concatenate([top_j, jj.astype(np.int32)])
            del S
            if len(top_s) > 2 * MAX_CANDIDATES:
                k = np.argpartition(-top_s, MAX_CANDIDATES)[:MAX_CANDIDATES]
                top_s, top_i, top_j = top_s[k], top_i[k], top_j[k]
        order = np.argsort(-top_s)[:MAX_CANDIDATES]
        cache = OrderedDict()
        def sh(i):
            if i in cache:
                cache.move_to_end(i); return cache[i]
            b = c.execute('SELECT body FROM fts WHERE rowid=?', (rows[i]['id'],)).fetchone()
            v = cache[i] = shingles(b[0] if b else '')
            if len(cache) > SHINGLE_CACHE:
                cache.popitem(last=False)
            return v
        for k in order:
            v, i, j = float(top_s[k]), int(top_i[k]), int(top_j[k])
            a, b = rows[i], rows[j]
            if a['hash'] and a['hash'] == b['hash']:
                continue          # already an exact duplicate
            if pair_key(a['path'], b['path']) in kept:
                continue
            # Same family (Invoice/INV/…) with different numbers = different documents, not near copies.
            if different_numbered_docs(a['name'] or a['path'], b['name'] or b['path']):
                continue
            A, B = sh(i), sh(j)
            if not len(A) or not len(B):
                continue
            inter = len(np.intersect1d(A, B, assume_unique=True))
            jac = inter / (len(A) + len(B) - inter); con = inter / min(len(A), len(B))
            if jac >= NEAR_JACCARD or con >= NEAR_CONTAIN:
                fa, fb = _file(a), _file(b)
                if not (os.path.exists(fa['path']) and os.path.exists(fb['path'])):
                    continue
                near.append({'key': pair_key(a['path'], b['path']), 'files': [fa, fb], 'meaning': round(v, 3),
                             'overlap': round(jac, 3), 'contained': round(con, 3),
                             'can_merge': a['ext'] in extract.MERGEABLE and b['ext'] in extract.MERGEABLE})
        near.sort(key=lambda p: -p['overlap'])
        near = near[:300]
    return {'exact': exact, 'near': near, 'checked_docs': len(rows), 'finished': time.strftime('%Y-%m-%dT%H:%M:%S')}


def keep_both(engine, key):
    c = engine.db.conn()
    c.execute('INSERT OR REPLACE INTO keep_both(key,created) VALUES(?,?)', (key, time.strftime('%Y-%m-%dT%H:%M:%S')))
    c.commit()
    engine.dupes.invalidate()


def same_content(paths):
    """Hash the files again, now. True only if every file still exists and all are byte-for-byte equal."""
    import hashlib
    hs = []
    for p in paths:
        try:
            b = hashlib.blake2b(digest_size=20)
            with open(p, 'rb') as f:
                for blk in iter(lambda: f.read(1 << 20), b''):
                    b.update(blk)
            hs.append(b.hexdigest())
        except OSError:
            return {'same': False, 'reason': '%s could not be read.' % os.path.basename(p)}
    return {'same': len(set(hs)) == 1, 'reason': '' if len(set(hs)) == 1 else 'The files are no longer identical.'}
