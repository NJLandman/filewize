"""Speed check on a bulk SAMPLE set: python measure_speed.py <python> <engine-dir> <model-dir> <sandbox> <data-dir> [gentle]"""
import json, os, subprocess, sys, time, urllib.request
py, eng, model, sand, data = sys.argv[1:6]
os.makedirs(data, exist_ok=True)
json.dump({'roots': [os.path.join(sand, n) for n in ('Documents', 'Desktop', 'Downloads')]}, open(os.path.join(data, 'engine-config.json'), 'w'))
t0 = time.time(); p = subprocess.Popen([py, '-m', 'fwengine', '--data', data, '--model', model, '--gentle', sys.argv[6] if len(sys.argv) > 6 else '0'], cwd=eng)
while not os.path.exists(os.path.join(data, 'engine.json')): time.sleep(0.05)
i = json.load(open(os.path.join(data, 'engine.json')))
def call(path, body=None):
    r = urllib.request.Request('http://127.0.0.1:%d%s' % (i['port'], path), data=None if body is None else json.dumps(body).encode(), headers={'X-FileWize-Token': i['token']})
    return json.loads(urllib.request.urlopen(r, timeout=60).read())
marks = {}
while True:
    s = call('/status')
    if s['last_scan'] and 'list' not in marks: marks['list'] = time.time() - t0; tq = time.time(); r = call('/search', {'q': 'report 0042'}); marks['name_query_ms_during_read'] = r['ms']
    if s['text_wait'] == 0 and 'text' not in marks and s['last_scan']: marks['text'] = time.time() - t0
    if s['first_read_done']: marks['all'] = time.time() - t0; break
    time.sleep(0.2)
q = [call('/search', {'q': x})['ms'] for x in ('solvency capital', 'the meeting about student pricing', 'hilux', 'what did the builder charge')]
print(json.dumps(marks), 'files', s['total'], 'readable', s['readable'], 'speed', s['speed'], 'query ms', q)
t = time.time(); d = call('/duplicates')
while d['state'] != 'ready': time.sleep(0.2); d = call('/duplicates')
print('dupes', round(time.time() - t, 2), 's exact', len(d['exact']), 'near', len(d['near']))
call('/shutdown', {}); p.wait()
print('index MB', round(sum(os.path.getsize(os.path.join(data, x)) for x in os.listdir(data) if x.startswith('index.db')) / 1e6, 2))
