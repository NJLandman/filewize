"""Cleanup endpoint tests on SAMPLE files only (no real user files).
Usage: python3 test_cleanup.py <python> <engine-dir> <model-dir> <sandbox> <data-dir>
"""
import json, os, shutil, subprocess, sys, time, urllib.request

py, eng_dir, model, sand, data = sys.argv[1:6]
shutil.rmtree(data, ignore_errors=True)
os.makedirs(data, exist_ok=True)
roots = [os.path.join(sand, n) for n in ('Documents', 'Desktop', 'Downloads')]
json.dump({'roots': roots, 'paused': False}, open(os.path.join(data, 'engine-config.json'), 'w'))
proc = subprocess.Popen([py, '-m', 'fwengine', '--data', data, '--model', model, '--gentle', '0', '--parent-pid', str(os.getpid())], cwd=eng_dir)
for _ in range(200):
    if os.path.exists(os.path.join(data, 'engine.json')): break
    time.sleep(0.1)
info = json.load(open(os.path.join(data, 'engine.json')))
base = 'http://127.0.0.1:%d' % info['port']

def call(path, body=None):
    req = urllib.request.Request(base + path, data=None if body is None else json.dumps(body).encode(),
                                 headers={'X-FileWize-Token': info['token'], 'Content-Type': 'application/json'})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read())

ok = fail = 0
def check(name, cond, extra=''):
    global ok, fail
    if cond: ok += 1; print('  ok  ', name)
    else: fail += 1; print('  FAIL', name, extra)

# wait until listing has finished (first_read may still be running for meaning)
t0 = time.time()
while time.time() - t0 < 120:
    s = call('/status')
    if s.get('last_scan') and int(s.get('total') or 0) >= 5:
        break
    time.sleep(0.2)
s = call('/status')
check('listed sample files', int(s.get('total') or 0) >= 5, s)

# same name
sn = call('/cleanup/same-name')
names = [g['name'] for g in sn['groups']]
check('same name: Report 2026.txt in group', 'Report 2026.txt' in names, names)
g = next(g for g in sn['groups'] if g['name'] == 'Report 2026.txt')
check('same name: at least 2 folders', int(g['folders']) >= 2 and len(g['files']) >= 2, g)
dirs = {f['dir'] for f in g['files']}
check('same name: paths under sandbox', all(f['path'].startswith(sand) for f in g['files']), list(dirs)[:3])

# large files
lg = call('/cleanup/large-files')
check('large: finds 50MB+ sample', any(f['name'] == 'big-sample-video.bin' for f in lg['files']), [f['name'] for f in lg['files']])
check('large: min_size is 50 MB', int(lg['min_size']) == 50 * 1024 * 1024, lg['min_size'])

# empty folders
em = call('/cleanup/empty-folders')
paths = [f['path'] for f in em['folders']]
check('empty: EmptyOne listed', any(p.endswith('EmptyOne') for p in paths), paths)
check('empty: ChildEmpty listed', any(p.endswith('ChildEmpty') for p in paths), paths)
check('empty: ParentEmpty not listed (has child)', not any(p.rstrip('/').endswith('ParentEmpty') and not p.rstrip('/').endswith('ChildEmpty') for p in paths) or
      not any(os.path.basename(p) == 'ParentEmpty' for p in paths), paths)
# clearer ParentEmpty check
check('empty: ParentEmpty absent', not any(os.path.basename(p) == 'ParentEmpty' for p in paths), paths)

# nothing deleted by these endpoints
check('sample large file still on disk', os.path.exists(os.path.join(sand, 'Downloads', 'big-sample-video.bin')))
check('empty folder still on disk', os.path.isdir(os.path.join(sand, 'Documents', 'EmptyOne')))

call('/shutdown', {})
try: proc.wait(15)
except Exception: proc.kill()
print('RESULT %d ok, %d failed' % (ok, fail))
sys.exit(1 if fail else 0)
