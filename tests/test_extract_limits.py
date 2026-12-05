"""Security audit fixes 3 and 4 (9 Nov 2026): document readers stay fast and small on hostile files.
Usage: python test_extract_limits.py [engine-dir]     (makes its own files in a temp folder, deletes them after)
Checks: a zip-bomb .docx/.xlsx/.pptx/.odt is capped quickly with little memory; a big HTML page and an HTML email
with many unclosed <script> tags finish quickly; normal documents still read; a file the engine was stuck on is
not tried again on the next start."""
import os, sys, tempfile, time, zipfile, shutil, threading, tracemalloc
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, '..', 'engine'))
from fwengine import extract
ok = fail = 0
def check(name, cond, extra=''):
    global ok, fail
    if cond: ok += 1; print('  ok  ', name)
    else: fail += 1; print('  FAIL', name, extra)

def timed(fn, *a):
    """-> (result, seconds, peak MB). Time is measured on a plain run; memory on a second run under tracemalloc (slower)."""
    t0 = time.time(); r = fn(*a); dt = time.time() - t0
    tracemalloc.start(); fn(*a); peak = tracemalloc.get_traced_memory()[1]; tracemalloc.stop()
    print('   measured: %.2f s, peak %.0f MB (%s)' % (dt, peak / 1e6, os.path.basename(a[0])))
    return r, dt, peak / 1e6

W = '{http://schemas.openxmlformats.org/wordprocessingml/2006/main}'
tmp = tempfile.mkdtemp(prefix='fw-limits-')
try:
    def bomb_zip(path, parts):
        with zipfile.ZipFile(path, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
            for name, gen in parts:
                with z.open(name, 'w', force_zip64=True) as f:
                    for chunk in gen(): f.write(chunk)
        return path
    # 1. the audit's case: a ~1.5 MB .docx that unpacks to about 1.5 GB (one huge paragraph of text)
    def doc_gen(total=1500 * 1024 * 1024):
        yield b'<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>'
        block = b'A' * (1 << 20)
        for _ in range(total >> 20): yield block
        yield b'</w:t></w:r></w:p></w:body></w:document>'
    p = bomb_zip(os.path.join(tmp, 'bomb.docx'), [('word/document.xml', doc_gen)])
    sz = os.path.getsize(p); full = zipfile.ZipFile(p).getinfo('word/document.xml').file_size
    print('   bomb.docx %.1f MB on disk, %.0f MB unpacked' % (sz / 1e6, full / 1e6))
    t, dt, mb = timed(extract.extract, p, 'docx')
    check('zip-bomb .docx (1.5 GB unpacked) is capped in under 5 s', dt < 5, '%.1f s' % dt)
    check('zip-bomb .docx uses under 200 MB of memory', mb < 200, '%.0f MB' % mb)
    check('zip-bomb .docx keeps at most the normal text limit', len(t) <= extract.MAX_CHARS, len(t))
    # 2. millions of tiny elements (memory from the parse tree, not the text)
    def many_gen():
        yield b'<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>'
        blk = b'<w:x/>' * 100000
        for _ in range(2000): yield blk
        yield b'</w:body></w:document>'
    p = bomb_zip(os.path.join(tmp, 'many.docx'), [('word/document.xml', many_gen)])
    t, dt, mb = timed(extract.extract, p, 'docx')
    check('.docx with a billion bytes of empty tags: under 10 s, under 200 MB', dt < 10 and mb < 200, '%.1f s %.0f MB' % (dt, mb))
    # 3. very deep nesting
    def deep_gen():
        yield b'<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        for _ in range(100): yield b'<w:x>' * 100000
    p = bomb_zip(os.path.join(tmp, 'deep.docx'), [('word/document.xml', deep_gen)])
    t, dt, mb = timed(extract.extract, p, 'docx')
    check('.docx nested 10 million deep: under 5 s, under 200 MB', dt < 5 and mb < 200, '%.1f s %.0f MB' % (dt, mb))
    # 4. spreadsheet bomb: one row with millions of cells, plus huge shared strings
    def sheet_gen():
        yield b'<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1">'
        blk = b'<c><v>1</v></c>' * 50000
        for _ in range(2000): yield blk
        yield b'</row></sheetData></worksheet>'
    def ss_gen():
        yield b'<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        blk = b'<si><t>x</t></si>' * 50000
        for _ in range(2000): yield blk
        yield b'</sst>'
    p = bomb_zip(os.path.join(tmp, 'bomb.xlsx'), [('xl/sharedStrings.xml', ss_gen), ('xl/worksheets/sheet1.xml', sheet_gen)])
    t, dt, mb = timed(extract.extract, p, 'xlsx')
    check('zip-bomb .xlsx (one giant row, huge shared strings): under 10 s, under 200 MB', dt < 10 and mb < 200, '%.1f s %.0f MB' % (dt, mb))
    # 5. many parts (pptx with 20,000 slides) and an ODF bomb
    p = os.path.join(tmp, 'many.pptx')
    with zipfile.ZipFile(p, 'w') as z:
        for i in range(extract.ZIP_MAX_MEMBERS + 5): z.writestr('ppt/slides/slide%d.xml' % i, b'<a/>')
    t, dt, mb = timed(extract.extract, p, 'pptx')
    check('.pptx with more parts than the limit: nothing read, quickly', t == '' and dt < 5, '%r %.1f s' % (t[:30], dt))
    p = bomb_zip(os.path.join(tmp, 'bomb.odt'), [('content.xml', lambda: (b'<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"><text:p>' if i == 0 else b'B' * (1 << 20) for i in range(1500)))])
    t, dt, mb = timed(extract.extract, p, 'odt')
    check('zip-bomb .odt: under 5 s, under 200 MB', dt < 5 and mb < 200, '%.1f s %.0f MB' % (dt, mb))
    # 6. normal documents still read
    p = os.path.join(tmp, 'ok.docx')
    with zipfile.ZipFile(p, 'w') as z:
        z.writestr('word/document.xml', '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>Hello solvency</w:t></w:r><w:r><w:t> ratio</w:t></w:r></w:p><w:p><w:r><w:t>Second line</w:t></w:r></w:p></w:body></w:document>')
        z.writestr('word/header1.xml', '<w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:p><w:r><w:t>Head</w:t></w:r></w:p></w:hdr>')
    check('normal .docx still reads (body + header)', extract.extract(p, 'docx') == 'Hello solvency ratio\nSecond line\nHead', repr(extract.extract(p, 'docx')))
    p = os.path.join(tmp, 'ok.xlsx')
    with zipfile.ZipFile(p, 'w') as z:
        z.writestr('xl/sharedStrings.xml', '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><si><t>Name</t></si><si><t>Bobotie</t></si></sst>')
        z.writestr('xl/worksheets/sheet1.xml', '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c t="s"><v>0</v></c><c><v>12</v></c></row><row r="2"><c t="s"><v>1</v></c><c t="inlineStr"><is><t>inline</t></is></c></row></sheetData></worksheet>')
    check('normal .xlsx still reads (shared + inline strings)', extract.extract(p, 'xlsx') == 'Name 12\nBobotie inline', repr(extract.extract(p, 'xlsx')))
    p = os.path.join(tmp, 'ok.pptx')
    with zipfile.ZipFile(p, 'w') as z:
        for i, s in ((2, 'Two'), (1, 'One'), (10, 'Ten')):
            z.writestr('ppt/slides/slide%d.xml' % i, '<p:sld xmlns:p="p" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:p><a:r><a:t>%s</a:t></a:r></a:p></p:sld>' % s)
    check('normal .pptx still reads in slide order', extract.extract(p, 'pptx') == 'One\n\nTwo\n\nTen', repr(extract.extract(p, 'pptx')))

    # ---------- fix 4: HTML and email ----------
    page = '<html><body><p>Before</p>' + '<script>var a=1;' * 80000 + '</body></html>'   # many opening tags, no closing one
    print('   evil.html %.1f MB' % (len(page) / 1e6))
    p = os.path.join(tmp, 'evil.html'); open(p, 'w').write(page)
    t, dt, mb = timed(extract.extract, p, 'html')
    check('1.2 MB page with 80,000 unclosed <script> tags finishes in under 1 s', dt < 1, '%.2f s' % dt)
    check('... and keeps the text before the script', t.startswith('Before'), repr(t[:40]))
    p = os.path.join(tmp, 'lt.html'); open(p, 'w').write('<' * 1_200_000)
    t, dt, mb = timed(extract.extract, p, 'html')
    check('1.2 MB of "<" with no ">" finishes in under 1 s', dt < 1, '%.2f s' % dt)
    p = os.path.join(tmp, 'mixed.html'); open(p, 'w').write(('<style>x{}</style><p>Keep &amp; this</p><SCRIPT type="x">bad()</SCRIPT >' * 20000))
    t, dt, mb = timed(extract.extract, p, 'html')
    check('page with 20,000 closed script/style blocks: under 1 s, scripts gone, text kept', dt < 1 and 'bad()' not in t and 'x{}' not in t and 'Keep & this' in t, '%.2f s %r' % (dt, t[:60]))
    p = os.path.join(tmp, 'ok.html'); open(p, 'w').write('<html><head><style>body{color:red}</style><script>alert(1)</script></head><body><h1>Title</h1><p>Line one<br>Line two</p><div>caf&eacute;</div></body></html>')
    t = extract.extract(p, 'html')
    check('normal page: text kept, script and style gone', 'Title' in t and 'Line one\nLine two' in t and 'café' in t and 'alert' not in t and 'color' not in t, repr(t))
    eml = ('From: a@example.com\r\nTo: b@example.com\r\nSubject: Evil\r\nMIME-Version: 1.0\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<p>Hi</p>' + '<script>x' * 80000)
    p = os.path.join(tmp, 'evil.eml'); open(p, 'w', newline='').write(eml)
    t, dt, mb = timed(extract.extract, p, 'eml')
    check('HTML email with 80,000 unclosed <script> tags finishes in under 2 s', dt < 2 and 'Subject: Evil' in t and 'Hi' in t, '%.2f s %r' % (dt, t[:60]))

    # ---------- fix 4: a file the engine was stuck on is not tried again on every start ----------
    from fwengine import engine as E
    data = os.path.join(tmp, 'data'); os.makedirs(data)
    eng = E.Engine(data, os.path.join(tmp, 'no-model'), gentle=0)
    c = eng.db.conn()
    c.execute("INSERT INTO files(path,path_l,name,name_l,ext,kind,dir,root,size,mtime,text_state) VALUES('C:/x/stuck.html','c:/x/stuck.html','stuck.html','stuck.html','html','text','C:/x','C:/x',1,1,4)")
    c.execute("INSERT INTO files(path,path_l,name,name_l,ext,kind,dir,root,size,mtime,text_state) VALUES('C:/x/fine.txt','c:/x/fine.txt','fine.txt','fine.txt','txt','text','C:/x','C:/x',1,1,1)")
    c.commit()
    n = eng.recover_unfinished_reads()
    st = dict(c.execute('SELECT name, text_state FROM files').fetchall())
    check('file left "being read" at the last stop is recorded as could-not-read', n == 1 and st == {'stuck.html': 3, 'fine.txt': 1}, '%d %r' % (n, st))
    check('... and it is not picked up again', c.execute('SELECT COUNT(*) FROM files WHERE text_state=0').fetchone()[0] == 0)
    check('... and the engine log names it', 'stuck.html' in open(os.path.join(data, 'engine-errors.log'), encoding='utf-8').read())
    # the mark is written before a file is read: simulate a read that never returns
    c.execute("INSERT INTO files(path,path_l,name,name_l,ext,kind,dir,root,size,mtime,text_state) VALUES(?,?,?,?,?,?,?,?,1,9e9,0)",
              (os.path.join(tmp, 'hang.html'),) * 2 + ('hang.html', 'hang.html', 'html', 'text', tmp, tmp))
    c.commit(); open(os.path.join(tmp, 'hang.html'), 'w').write('<p>x</p>')
    gate = threading.Event(); real = extract.extract
    extract.extract = lambda path, ext: (gate.wait(30), '')[1]
    th = threading.Thread(target=eng.read_batch, daemon=True); th.start(); time.sleep(1.0)
    import sqlite3
    other = sqlite3.connect(os.path.join(data, 'index.db'))
    seen = other.execute("SELECT text_state FROM files WHERE name='hang.html'").fetchone()[0]; other.close()
    gate.set(); th.join(10); extract.extract = real
    check('while a file is being read, the index already shows state 4 (saved before reading)', seen == 4, seen)
finally:
    shutil.rmtree(tmp, ignore_errors=True)
print('RESULT ok=%d fail=%d' % (ok, fail))
sys.exit(1 if fail else 0)
