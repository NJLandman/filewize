"""Search model check: loads the bundled model and prints a fingerprint of its output, so two engine builds can be compared.
Usage: python embed_check.py <engine-dir> <model-dir> [out.json]"""
import json, sys
sys.path.insert(0, sys.argv[1])
import numpy as np
from fwengine.embed import Embedder
e = Embedder(sys.argv[2])
docs = ['Letter to Mr Botha about the solvency capital requirement of the fund.',
        'Quote for fixing the leaking roof and replacing the gutters.',
        'Bobotie recipe: mince, curry powder, bread soaked in milk, egg custard on top.',
        'Kruger National Park booking for four nights at Skukuza rest camp.',
        'SARS eFiling reminder: submit your income tax return before the deadline.']
queries = ['the letter about the solvency ratio', 'roof repair price', 'cooking with mince', 'game reserve holiday', 'tax deadline']
D = np.asarray(e.passages(docs), dtype=np.float32); Q = np.asarray([e.query(q) for q in queries], dtype=np.float32)
S = Q @ D.T
out = {'python': sys.version.split()[0], 'shape': list(D.shape), 'top': [int(i) for i in S.argmax(1)], 'scores': [[round(float(x), 5) for x in r] for r in S],
       'vec0': [round(float(x), 5) for x in D[0][:8]]}
print(json.dumps(out))
if len(sys.argv) > 3: json.dump({'D': D.tolist(), 'Q': Q.tolist(), **out}, open(sys.argv[3], 'w'))
