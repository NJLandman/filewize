"""End-to-end engine test on SAMPLE files only. Usage:
python test_engine.py <python-for-engine> <engine-dir> <model-dir> <sandbox-with-samples> <data-dir>
Starts the engine, waits for the first read, then checks search, filters, preview, related, duplicates, merge."""
import json, os, shutil, subprocess, sys, time, urllib.request

py, eng_dir, model, sand, data = sys.argv[1:6]
os.makedirs(data, exist_ok=True)
roots = [os.path.join(sand, n) for n in ('Documents', 'Desktop', 'Downloads')]
json.dump({'roots': roots, 'paused': False}, open(os.path.join(data, 'engine-config.json'), 'w'))
t_start = time.time()
proc = subprocess.Popen([py, '-m', 'fwengine', '--data', data, '--model', model, '--gentle', '0', '--parent-pid', str(os.getpid())], cwd=eng_dir)
for _ in range(200):
    if os.path.exists(os.path.join(data, 'engine.json')): break
    time.sleep(0.1)
info = json.load(open(os.path.join(data, 'engine.json')))
base = 'http://127.0.0.1:%d' % info['port']
def call(path, body=None, token=info['token']):
    req = urllib.request.Request(base + path, data=None if body is None else json.dumps(body).encode(), headers={'X-FileWize-Token': token, 'Content-Type': 'application/json'})
    with urllib.request.urlopen(req, timeout=60) as r: return json.loads(r.read())
ok = fail = 0
def check(name, cond, extra=''):
    global ok, fail
    if cond: ok += 1; print('  ok  ', name)
    else: fail += 1; print('  FAIL', name, extra)
names = lambda res: [r['name'] for r in res['results']]

# filename search must work as soon as listing is done (before meaning is ready)
t0 = time.time()
while True:
    s = call('/status')
    if s['last_scan']: break
    time.sleep(0.05)
r = call('/search', {'q': 'botha'})
check('name search right after listing (%.2fs after start)' % (time.time() - t_start), 'Letter to Botha.docx' in names(r))
while True:
    s = call('/status')
    if s['first_read_done']: break
    time.sleep(0.2)
t_read = time.time() - t_start
print('first read done in %.1fs: %s' % (t_read, {k: s[k] for k in ('total', 'readable', 'vec_done', 'speed')}))
try:
    call('/ping', token='wrong'); check('wrong token refused', False)
except urllib.error.HTTPError as e: check('wrong token refused', e.code == 403)

r = call('/search', {'q': 'Botha'});  check('filename search', 'Letter to Botha.docx' in names(r) and r['results'][0]['match'][0] == 'name')
r = call('/search', {'q': 'quota-share reinsurance'}); check('words inside .docx', 'Letter to Botha.docx' in names(r))
r = call('/search', {'q': 'geyser bursts'}); check('words inside .pdf', 'Insurance policy summary.pdf' in names(r))
r = call('/search', {'q': 'gutters'}); check('words inside .doc (Word 97)', 'Old minutes 2009.doc' in names(r))
r = call('/search', {'q': 'IRP5'}); check('words inside .rtf', 'eFiling reminders.rtf' in names(r))
r = call('/search', {'q': 'school fees'}); check('words inside .xlsx', 'Household budget 2026.xlsx' in names(r))
r = call('/search', {'q': 'Engen'}); check('words inside .csv', 'Bank export March.csv' in names(r))
r = call('/search', {'q': 'discount codes'}); check('words inside .txt/.md', 'Pricing meeting.txt' in names(r))
r = call('/search', {'q': 'online shop'}); check('words inside .pptx', 'FileWize launch.pptx' in names(r))
r = call('/search', {'q': 'chimney'}); check('words inside .eml', 'Quote for roof repairs.eml' in names(r))
r = call('/search', {'q': 'loodgieter'}); check('Afrikaans words inside', 'Boodskaplys.txt' in names(r))
r = call('/search', {'q': 'solvency'}); check('skipped folders never indexed', not any(('node_modules' in os.path.relpath(x['path'], sand)) or ('AppData' in os.path.relpath(x['path'], sand)) or '~$' in x['name'] for x in r['results']), names(r))
r = call('/search', {'q': 'the letter about the solvency ratio'}); check('meaning: solvency letter first', names(r)[:1] == ['Letter to Botha.docx'], [(x['name'], x['match']) for x in r['results'][:5]])
print('     solvency ->', [(x['name'], x['match'], x.get('meaning')) for x in r['results'][:6]], r['ms'], 'ms')
r = call('/search', {'q': 'regulator worried about our capital'}); check('meaning: no shared words', 'Capital ratio memo.docx' in names(r)[:3] or 'Letter to Botha.docx' in names(r)[:3], names(r)[:5])
r = call('/search', {'q': 'what did the builder charge to fix the roof'}); check('meaning: roof quote', names(r)[:1] == ['Quote for roof repairs.eml'], names(r)[:5])
r = call('/search', {'q': 'game reserve holiday itinerary'}); check('meaning: Kruger', names(r)[:1] == ['Kruger 2026.md'], names(r)[:5])
r = call('/search', {'q': 'income tax return deadline'}); check('meaning: tax', names(r)[:1] == ['eFiling reminders.rtf'], names(r)[:5])
r = call('/search', {'q': 'pricing', 'filters': {'type': 'text'}}); check('filter: type', r['results'] and all(x['kind'] == 'text' for x in r['results']), names(r))
r = call('/search', {'q': 'minutes', 'filters': {'days': -365}}); check('filter: older than a year', names(r) == ['Old minutes 2009.doc'], names(r))
r = call('/search', {'q': 'pricing', 'filters': {'days': 30}}); check('filter: past month', 'student pricing (old).md' not in names(r) and 'Pricing meeting.txt' in names(r), names(r))
r = call('/search', {'q': 'botha', 'filters': {'folder': os.path.join(sand, 'Downloads')}}); check('filter: location', [x['path'] for x in r['results']] == [os.path.join(sand, 'Downloads', 'Letter to Botha.docx')], names(r))
r = call('/search', {'q': '', 'filters': {'type': 'pdf'}}); check('filter only (all PDFs)', sorted(names(r)) == ['Insurance policy summary (1).pdf', 'Insurance policy summary.pdf'], names(r))
r = call('/search', {'q': 'screenshot', 'filters': {'max_size': 1024 * 1024}}); check('filter: size under 1 MB', len(r['results']) == 2, names(r))
r = call('/search', {'q': 'screenshot', 'filters': {'min_size': 10 * 1024 * 1024}}); check('filter: size over 10 MB', len(r['results']) == 0, names(r))
if sys.platform == 'win32':
    import ctypes
    from ctypes import wintypes
    k = ctypes.WinDLL('kernel32'); k.OpenProcess.restype = wintypes.HANDLE; k.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
    k.GetPriorityClass.argtypes = [wintypes.HANDLE]; k.GetPriorityClass.restype = wintypes.DWORD
    hp = k.OpenProcess(0x1000, False, proc.pid); pc = k.GetPriorityClass(hp) if hp else 0
    check('engine runs below normal priority', pc in (0x4000, 0x40), hex(pc))
else:
    check('engine runs at lower priority', os.getpriority(os.PRIO_PROCESS, proc.pid) > os.getpriority(os.PRIO_PROCESS, 0), '')
p = call('/preview', {'path': os.path.join(sand, 'Documents', 'Work', 'Letter to Botha.docx')})
check('preview text', 'solvency capital requirement' in p['text'])
print('     related to letter ->', [(x['name'], x['similarity']) for x in p['related']])
check('related documents', 'Capital ratio memo.docx' in [x['name'] for x in p['related']])
p = call('/preview', {'path': os.path.join(sand, 'Documents', 'Notes', 'Student pricing - full notes.md')})
print('     related to notes ->', [(x['name'], x['similarity']) for x in p['related']])

# duplicates
for _ in range(100):
    d = call('/duplicates')
    if d['state'] == 'ready' and 'checked_docs' in d: break
    time.sleep(0.2)
ex = [sorted(f['name'] for f in g['files']) for g in d['exact']]
print('     exact ->', ex)
print('     near  ->', [([f['name'] for f in p['files']], p['overlap'], p['contained'], p['can_merge']) for p in d['near']])
check('exact: copied PDF', ['Insurance policy summary (1).pdf', 'Insurance policy summary.pdf'] in ex)
check('exact: copied docx', ['Letter to Botha.docx', 'Letter to Botha.docx'] in ex)
check('exact: copied txt and png', ['Bobotie.txt', 'bobotie copy.txt'] in ex and ['Screenshot 2026-10-01 (2).png', 'Screenshot 2026-10-01.png'] in ex)
nn = [sorted(f['name'] for f in p['files']) for p in d['near']]
check('near: the two student pricing notes', ['Student pricing - full notes.md', 'student pricing (old).md'] in nn, nn)
check('near: the two Hilux Word files (no merge offered)', any(sorted(f['name'] for f in p['files']) == ['Hilux service - copy for insurance.docx', 'Hilux service.docx'] and not p['can_merge'] for p in d['near']), nn)
check('near: capital memo is NOT a near-duplicate of the letter', not any('Capital ratio memo.docx' in x for x in nn))
check('summary present', all(f['summary'] for g in d['exact'] for f in g['files'] if f['kind'] != 'image'))
# keep both
pdfkey = [g['key'] for g in d['exact'] if g['files'][0]['ext'] == 'pdf'][0]
call('/keep-both', {'key': pdfkey})
for _ in range(100):
    d = call('/duplicates'); 
    if d['state'] == 'ready': break
    time.sleep(0.2)
time.sleep(0.5); d = call('/duplicates')
check('keep both: no longer flagged', not any(g['key'] == pdfkey for g in d['exact']))

# merge
a = os.path.join(sand, 'Documents', 'Notes', 'Student pricing - full notes.md'); b = os.path.join(sand, 'Documents', 'Notes', 'student pricing (old).md')
before_a, before_b = open(a, 'rb').read(), open(b, 'rb').read()
m = call('/merge-preview', {'a': b, 'b': a})
check('merge: richer file is the target', m['ok'] and m['target'] == a and m['thin'] == b)
check('merge: one paragraph to fold in', m['added'] == 1 and any(s['added'] and 'school computer labs' in s['text'] for s in m['segments']))
check('merge preview writes nothing', open(a, 'rb').read() == before_a and open(b, 'rb').read() == before_b)
x = call('/merge-preview', {'a': os.path.join(sand, 'Documents', 'Work', 'Letter to Botha.docx'), 'b': os.path.join(sand, 'Downloads', 'Capital ratio memo.docx')})
check('merge refused for Word files', not x['ok'] and 'plain-text' in x['reason'])
bad = call('/merge-apply', {'a': a, 'b': b, 'target': a, 'token': 'stale'})
check('merge: stale token refused', not bad['ok'] and open(a, 'rb').read() == before_a)
r = call('/merge-apply', {'a': a, 'b': b, 'target': a, 'token': m['token']})
after = open(a, 'rb').read().decode('utf-8')
check('merge applied into the richer file', r['ok'] and 'school computer labs' in after and 'search by meaning' in after and after.count('Meeting notes') == 1)
check('merge: backup is the old target, byte for byte', open(r['backup'], 'rb').read() == before_a)
check('merge: thinner file untouched', open(b, 'rb').read() == before_b)
check('merge: CRLF kept', b'\r\n' in open(a, 'rb').read() and b'\n\n' not in open(a, 'rb').read().replace(b'\r\n', b''))
print('     merged file:\n' + '\n'.join('       | ' + l for l in after.splitlines()))
time.sleep(1.5)
r2 = call('/search', {'q': 'computer labs'}); check('merged file re-read', 'Student pricing - full notes.md' in names(r2), names(r2))
# forget after the window deletes a file
f = call('/forget', {'path': b}); check('forget', f['ok'])

# a new file is picked up by the next look
newf = os.path.join(sand, 'Documents', 'Fresh note.txt'); open(newf, 'w').write('Zebra crossing near the school needs new paint.\n')
call('/rescan', {}); t0 = time.time()
while time.time() - t0 < 20:
    r = call('/search', {'q': 'zebra crossing'})
    if 'Fresh note.txt' in names(r): break
    time.sleep(0.2)
check('new file picked up (%.1fs)' % (time.time() - t0), 'Fresh note.txt' in names(r))
os.remove(newf); call('/rescan', {}); time.sleep(1.5)
check('deleted file dropped', 'Fresh note.txt' not in names(call('/search', {'q': 'zebra'})))
s = call('/status'); print('status:', json.dumps({k: s[k] for k in ('total', 'readable', 'vec_done', 'speed', 'phase')}))
call('/shutdown', {}); proc.wait(15)
check('engine stopped, engine.json removed', proc.returncode == 0 and not os.path.exists(os.path.join(data, 'engine.json')))
# missing model: engine must keep running with name/text search, and say so (no endless errors)
d2 = data + '-nomodel'; shutil.rmtree(d2, ignore_errors=True); os.makedirs(d2)
json.dump({'roots': roots, 'paused': False}, open(os.path.join(d2, 'engine-config.json'), 'w'))
p2 = subprocess.Popen([py, '-m', 'fwengine', '--data', d2, '--model', os.path.join(data, 'no-such-model'), '--gentle', '0', '--parent-pid', str(os.getpid())], cwd=eng_dir)
try:
    for _ in range(100):
        if os.path.exists(os.path.join(d2, 'engine.json')): break
        time.sleep(0.2)
    i2 = json.load(open(os.path.join(d2, 'engine.json')))
    def call2(pth, body=None):
        rq = urllib.request.Request('http://127.0.0.1:%d%s' % (i2['port'], pth), data=json.dumps(body).encode() if body is not None else None,
                                    headers={'X-FileWize-Token': i2['token'], 'Content-Type': 'application/json'})
        return json.loads(urllib.request.urlopen(rq, timeout=30).read())
    st = {}
    for _ in range(150):
        st = call2('/status')
        if st.get('phase') == 'up to date': break
        time.sleep(0.2)
    check('no model: still reaches up to date', st.get('phase') == 'up to date', st.get('phase'))
    check('no model: says meaning is off', bool(st.get('meaning_error')), '')
    r2 = call2('/search', {'q': 'solvency letter'})
    check('no model: word search still works', any('Botha' in x['name'] for x in r2['results']), [x['name'] for x in r2['results']][:3])
finally:
    p2.terminate(); p2.wait(10); shutil.rmtree(d2, ignore_errors=True)
print('index size: %.2f MB' % (sum(os.path.getsize(os.path.join(data, x)) for x in os.listdir(data) if x.startswith('index.db')) / 1e6))
print('RESULT %d ok, %d failed' % (ok, fail))
sys.exit(1 if fail else 0)
