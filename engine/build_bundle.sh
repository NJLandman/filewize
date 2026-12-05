#!/usr/bin/env bash
# Builds the portable Windows engine folder (engine\python, engine\model, engine\fwengine) on Linux.
# No Windows build step and nothing installed on the PC: the result is copied next to FileWize.ps1.
# Usage: build_bundle.sh <work-dir> <out-dir>      (downloads are cached in <work-dir>, and checked on every run)
set -euo pipefail
W=$1; OUT=$2; HERE=$(cd "$(dirname "$0")" && pwd)
# Pinned downloads, each checked against a known SHA-256 (security audit 9 Nov 2026). A mismatch stops the build.
# Python 3.14.10 (25 Oct 2026; bundled Expat 2.9.0). Nico chose 3.14 on 9 Nov 2026 for the Expat fix
# (3.13.18 has it but is source only). sha256 as published on https://www.python.org/downloads/release/python-31410/
PYV=3.14.10; PYT=314; PY_SHA=90905e64a840557d8c1bc4f5b74db3d7ee85e3ffb217611cac1c7813acea4159
# Search model: Xenova/bge-small-en-v1.5 (MIT) at a fixed commit, not the changeable main branch.
M_REV=ea104dacec62c0de699686887e3f920caeb4f3e3
M=https://huggingface.co/Xenova/bge-small-en-v1.5/resolve/$M_REV
MODEL_SHA=6c9c6101a956d62dfb5e7190c538226c0c5bb9cb27b651234b6df063ee7dbfe4    # onnx/model_quantized.onnx (= Hugging Face LFS id)
TOK_SHA=d241a60d5e8f04cc1b2b3e9ef7a4921b27bf526d9f6050ab90f9267a1f9e5c66      # tokenizer.json
fetch() {   # fetch <file> <url> <sha256>: download once into the cache, check every time
  if [ ! -f "$1" ]; then curl -fsSLo "$1.part" "$2"; mv "$1.part" "$1"; fi
  echo "$3  $1" | sha256sum -c --quiet - || { echo "CHECKSUM MISMATCH: $1 ($2)" >&2; rm -f "$1"; exit 1; }
}
mkdir -p "$W/wheels" "$W/model" && cd "$W"
fetch "py-embed-$PYV.zip" "https://www.python.org/ftp/python/$PYV/python-$PYV-embed-amd64.zip" "$PY_SHA"
rm -f wheels/*.whl
"${PIP:-pip}" download --require-hashes --only-binary=:all: --no-deps --platform win_amd64 --python-version 3.14 -d wheels -r "$HERE/requirements-win.txt"
fetch model/model.onnx "$M/onnx/model_quantized.onnx" "$MODEL_SHA"
fetch model/tokenizer.json "$M/tokenizer.json" "$TOK_SHA"
echo '{"name":"bge-small-en-v1.5 (int8)","pooling":"cls","query_prefix":"Represent this sentence for searching relevant passages: ","max_tokens":512,"licence":"MIT"}' > model/model.json
rm -rf "$OUT" && mkdir -p "$OUT/python/Lib/site-packages"
unzip -q "py-embed-$PYV.zip" -d "$OUT/python"
rm -f "$OUT/python/python$PYT._pth"
printf 'python%s.zip\n.\nLib\\site-packages\n..\n' "$PYT" > "$OUT/python/python$PYT._pth"   # '..' = engine folder (fwengine)
rm -f "$OUT/python/_ssl.pyd" "$OUT/python/libssl-3.dll"                                    # never goes online
for w in wheels/*.whl; do unzip -qo "$w" -d "$OUT/python/Lib/site-packages"; done
SP="$OUT/python/Lib/site-packages"   # trim what the engine never uses (tests, converters, CLIs)
find "$SP" -type d -name tests -prune -exec rm -rf {} +
rm -rf "$SP"/onnxruntime/{transformers,tools,quantization,backend,datasets} "$SP/numpy/f2py" "$SP/pypdfium2_cli"
mkdir -p "$OUT/model" && cp model/model.onnx model/tokenizer.json model/model.json "$OUT/model/" && cp -r "$HERE/fwengine" "$OUT/fwengine"
find "$OUT" -name __pycache__ -prune -exec rm -rf {} +
du -sh "$OUT"
