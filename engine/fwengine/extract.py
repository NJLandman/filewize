"""Text out of documents. Standard library only, except PDF (pypdfium2) and Outlook .msg/.doc (olefile).
Every reader returns plain text, or '' when there is nothing readable. Nothing here writes files."""
import io, os, re, struct, time, zipfile, email, email.policy, html
from xml.etree import ElementTree as ET

MAX_CHARS = 300_000          # text kept per file (search inside); more than enough for normal documents
MAX_BYTES = 60 * 1024 * 1024  # bigger files are found by name only
# Office / OpenDocument files are ZIP archives. Limits on what one file may unpack (security audit 9 Nov 2026):
ZIP_MAX_MEMBERS = 10_000               # more entries than this: not a normal document, read nothing
ZIP_PART_MAX = 16 * 1024 * 1024        # at most this much is unpacked from any one part (the rest is ignored)
ZIP_TOTAL_MAX = 32 * 1024 * 1024       # and at most this much from the whole file
ZIP_READ_SECONDS = 10                  # and no more than this long on one file
XML_MAX_DEPTH = 500                    # deeper nesting than this: stop reading that part
XML_MAX_HELD = 100_000                 # elements kept in memory at once (inside one spreadsheet row or shared string)

KINDS = {
    'pdf': 'pdf',
    'docx': 'word', 'doc': 'word', 'docm': 'word', 'odt': 'word', 'rtf': 'text',
    'xlsx': 'sheet', 'xlsm': 'sheet', 'csv': 'sheet', 'tsv': 'sheet', 'xls': 'sheet', 'ods': 'sheet',
    'pptx': 'slides', 'ppt': 'slides', 'odp': 'slides', 'ppsx': 'slides',
    'txt': 'text', 'md': 'text', 'markdown': 'text', 'text': 'text', 'log': 'text', 'html': 'text', 'htm': 'text',
    'eml': 'email', 'msg': 'email',
    'jpg': 'image', 'jpeg': 'image', 'png': 'image', 'gif': 'image', 'bmp': 'image', 'webp': 'image', 'heic': 'image', 'tif': 'image', 'tiff': 'image',
    'mp4': 'video', 'mov': 'video', 'mkv': 'video', 'avi': 'video', 'wmv': 'video',
    'mp3': 'audio', 'wav': 'audio', 'm4a': 'audio', 'flac': 'audio',
    'zip': 'archive', 'rar': 'archive', '7z': 'archive',
}
READABLE = {'pdf', 'docx', 'docm', 'doc', 'odt', 'rtf', 'xlsx', 'xlsm', 'csv', 'tsv', 'ods', 'pptx', 'ppsx', 'odp',
            'txt', 'md', 'markdown', 'text', 'log', 'html', 'htm', 'eml', 'msg'}
MERGEABLE = {'txt', 'md', 'markdown', 'text'}   # plain-text notes only (see merge.py)


def kind_of(ext):
    return KINDS.get(ext, 'other')


def read_text_file(path, limit=MAX_CHARS * 4):
    with open(path, 'rb') as f:
        raw = f.read(limit)
    return decode_bytes(raw)[0]


def decode_bytes(raw):
    """-> (text, encoding, bom). Tries BOMs, then UTF-8, then Windows-1252 (never fails)."""
    for bom, enc in ((b'\xef\xbb\xbf', 'utf-8'), (b'\xff\xfe', 'utf-16-le'), (b'\xfe\xff', 'utf-16-be')):
        if raw.startswith(bom):
            return raw[len(bom):].decode(enc, errors='replace'), enc, bom
    try:
        return raw.decode('utf-8'), 'utf-8', b''
    except UnicodeDecodeError:
        return raw.decode('cp1252', errors='replace'), 'cp1252', b''


def _iter_ends(src, keep=None):
    """Yields each XML element when it ends, then drops it, so memory stays flat however big the part is.
    keep(tag) -> True for containers whose children the caller reads at the container's end (a row, a shared string).
    Stops quietly at XML_MAX_DEPTH, or when more than XML_MAX_HELD elements are held inside a kept container."""
    stack, held = [], 0
    for ev, el in ET.iterparse(src, events=('start', 'end')):
        if ev == 'start':
            stack.append(el)
            if len(stack) > XML_MAX_DEPTH:
                return
            continue
        stack.pop()
        yield el
        inside = keep is not None and any(keep(a.tag) for a in stack)
        if inside:
            held += 1
            if held > XML_MAX_HELD:
                return
        else:
            if keep is not None and keep(el.tag):
                held = 0
            if stack:
                stack[-1].remove(el)


def _xml_text(data, para_tags, text_tags):
    """data: bytes or a file-like stream. A cut-off or broken XML part gives the text read so far."""
    out, cur, total = [], [], 0
    src = io.BytesIO(data) if isinstance(data, (bytes, bytearray)) else data
    try:
        for el in _iter_ends(src):
            tag = el.tag.rsplit('}', 1)[-1]
            if tag in text_tags and el.text:
                cur.append(el.text)
            elif tag in ('tab',):
                cur.append('\t')
            elif tag in ('br', 'cr'):
                cur.append('\n')
            if tag in para_tags:
                if cur:
                    s = ''.join(cur); out.append(s); cur = []; total += len(s)
                el.clear()
                if total > MAX_CHARS:
                    break
    except ET.ParseError:
        pass
    if cur:
        out.append(''.join(cur))
    return '\n'.join(out)


class _Capped:
    """Reads one ZIP part as a stream, never more than the per-part and whole-file limits.
    Streams straight into the XML parser, so a part is never held in memory whole."""
    def __init__(self, z, name, budget):
        self.f = z.open(name); self.budget = budget
        self.left = min(ZIP_PART_MAX, budget[0])

    def read(self, n=-1):
        if self.left <= 0 or time.monotonic() > self.budget[1]:
            return b''
        n = self.left if n is None or n < 0 else min(n, self.left)
        b = self.f.read(n)
        self.left -= len(b); self.budget[0] -= len(b)
        return b

    def close(self):
        self.f.close()


def _open_zip(path):
    z = zipfile.ZipFile(path)
    if len(z.infolist()) > ZIP_MAX_MEMBERS:
        z.close(); raise ValueError('too many parts')
    return z, [ZIP_TOTAL_MAX, time.monotonic() + ZIP_READ_SECONDS]   # [bytes left, deadline]


def _zip_xml_text(z, name, budget, para_tags, text_tags):
    if budget[0] <= 0:
        return ''
    s = _Capped(z, name, budget)
    try:
        return _xml_text(s, para_tags, text_tags)
    finally:
        s.close()


def read_docx(path):
    z, budget = _open_zip(path)
    with z:
        names = set(z.namelist())
        parts = ['word/document.xml'] + sorted(n for n in names if re.match(r'word/(header|footer|footnotes|endnotes)\d*\.xml$', n))
        txt, total = [], 0
        for p in parts:
            if p in names:
                t = _zip_xml_text(z, p, budget, {'p'}, {'t'}); txt.append(t); total += len(t)
                if total > MAX_CHARS or budget[0] <= 0: break
    return '\n'.join(t for t in txt if t)


def read_pptx(path):
    z, budget = _open_zip(path)
    with z:
        def num(n):
            m = re.search(r'(\d+)\.xml$', n); return int(m.group(1)) if m else 0
        slides = sorted((n for n in z.namelist() if re.match(r'ppt/slides/slide\d+\.xml$', n)), key=num)
        notes = sorted((n for n in z.namelist() if re.match(r'ppt/notesSlides/notesSlide\d+\.xml$', n)), key=num)
        out, total = [], 0
        for s in slides + notes:
            t = _zip_xml_text(z, s, budget, {'p'}, {'t'}); out.append(t); total += len(t)
            if total > MAX_CHARS or budget[0] <= 0: break
        return '\n\n'.join(out)


def read_xlsx(path):
    z, budget = _open_zip(path)
    with z:
        names = z.namelist()
        shared, stotal = [], 0
        if 'xl/sharedStrings.xml' in names:
            src = _Capped(z, 'xl/sharedStrings.xml', budget)
            try:
                for el in _iter_ends(src, keep=lambda tag: tag.endswith('}si')):
                    if el.tag.endswith('}si'):
                        v = ''.join(t.text or '' for t in el.iter() if t.tag.endswith('}t')); el.clear()
                        stotal += len(v); shared.append(v if stotal <= MAX_CHARS * 4 else '')
            except ET.ParseError:
                pass
            finally:
                src.close()
        rows, total = [], 0
        for s in sorted(n for n in names if re.match(r'xl/worksheets/sheet\d+\.xml$', n)):
            if total > MAX_CHARS or budget[0] <= 0: break
            src = _Capped(z, s, budget)
            try:
                for el in _iter_ends(src, keep=lambda tag: tag.endswith('}row')):
                    if el.tag.endswith('}row'):
                        cells = []
                        for c in el:
                            if not c.tag.endswith('}c'):
                                continue
                            t = c.get('t'); v = None
                            for ch in c:
                                if ch.tag.endswith('}v'): v = ch.text
                                elif ch.tag.endswith('}is'): v = ''.join(x.text or '' for x in ch.iter() if x.tag.endswith('}t'))
                            if v is None: continue
                            if t == 's':
                                try: v = shared[int(v)]
                                except (ValueError, IndexError): continue
                            cells.append(v)
                        if cells:
                            line = '\t'.join(cells); rows.append(line); total += len(line)
                        el.clear()
                        if total > MAX_CHARS: break
            except ET.ParseError:
                pass
            finally:
                src.close()
        return '\n'.join(rows)


def read_odf(path):
    z, budget = _open_zip(path)
    with z:
        return _zip_xml_text(z, 'content.xml', budget, {'p', 'h'}, {'p', 'h', 'span', 's'})


def read_pdf(path):
    import pypdfium2 as pdfium
    pdf = pdfium.PdfDocument(path)
    try:
        out, total = [], 0
        for i in range(min(len(pdf), 300)):
            page = pdf[i]
            tp = page.get_textpage()
            t = tp.get_text_range()
            tp.close(); page.close()
            out.append(t); total += len(t)
            if total > MAX_CHARS: break
        return '\n'.join(out)
    finally:
        pdf.close()


def read_rtf(path):
    from striprtf.striprtf import rtf_to_text
    return rtf_to_text(read_text_file(path), errors='ignore')


_OPEN_BLOCK = re.compile(r'<(script|style)\b', re.I)
_CLOSE_BLOCK = {'script': re.compile(r'</script\s*>', re.I), 'style': re.compile(r'</style\s*>', re.I)}
_LINE_TAGS = re.compile(r'(?i)<br\s*/?>|</p>|</div>|</h\d>|</li>')
_ANY_TAG = re.compile(r'<[^<>]*>')   # stops at the next '<', so it can never scan the rest of the file again


def html_to_text(t):
    """Web page or HTML email -> plain text, in one pass (security audit 9 Nov 2026: the old
    script/style pattern took time that grew with the square of the file size). Drops script and
    style blocks; an unclosed block drops the rest of the file, as a browser would."""
    t = t[:MAX_CHARS * 4]
    out, pos = [], 0
    while True:
        m = _OPEN_BLOCK.search(t, pos)
        if not m:
            out.append(t[pos:]); break
        out.append(t[pos:m.start()]); out.append(' ')
        c = _CLOSE_BLOCK[m.group(1).lower()].search(t, m.end())
        if not c:
            break
        pos = c.end()
    t = _LINE_TAGS.sub('\n', ''.join(out))
    return html.unescape(_ANY_TAG.sub(' ', t))


def read_html(path):
    return html_to_text(read_text_file(path))


def read_eml(path):
    with open(path, 'rb') as f:
        msg = email.message_from_binary_file(f, policy=email.policy.default)
    head = '\n'.join(f'{h}: {msg[h]}' for h in ('Subject', 'From', 'To', 'Date') if msg[h])
    body = ''
    try:
        part = msg.get_body(preferencelist=('plain', 'html'))
        if part is not None:
            body = part.get_content()
            if part.get_content_type() == 'text/html':
                body = html_to_text(body)
    except Exception:
        pass
    return head + '\n\n' + body


def read_msg(path):
    import olefile
    with olefile.OleFileIO(path) as ole:
        def get(code):
            for suffix, enc in (('001F', 'utf-16-le'), ('001E', 'cp1252')):
                name = '__substg1.0_' + code + suffix
                if ole.exists(name):
                    return ole.openstream(name).read().decode(enc, errors='replace').rstrip('\x00')
            return ''
        subject, sender, to, body = get('0037'), get('0C1A') or get('5D01'), get('0E04'), get('1000')
        if not body:
            h = get('1013')
            if h: body = html_to_text(h)
    head = '\n'.join(x for x in (f'Subject: {subject}' if subject else '', f'From: {sender}' if sender else '', f'To: {to}' if to else '') if x)
    return head + '\n\n' + body


def read_doc(path):
    """Word 97-2003 .doc: follow the piece table (CLX) in the table stream. Text only."""
    import olefile
    with olefile.OleFileIO(path) as ole:
        wd = ole.openstream('WordDocument').read()
        if struct.unpack_from('<H', wd, 0)[0] != 0xA5EC:
            return ''
        flags = struct.unpack_from('<H', wd, 0x0A)[0]
        if flags & 0x0100:   # fEncrypted
            return ''
        table = ole.openstream('1Table' if flags & 0x0200 else '0Table').read()
        pos = 32
        csw = struct.unpack_from('<H', wd, pos)[0]; pos += 2 + csw * 2
        cslw = struct.unpack_from('<H', wd, pos)[0]; pos += 2 + cslw * 4
        pos += 2
        fc_clx, lcb_clx = struct.unpack_from('<II', wd, pos + 33 * 8)
        clx = table[fc_clx:fc_clx + lcb_clx]
        i = 0
        while i < len(clx) and clx[i] == 0x01:
            i += 3 + struct.unpack_from('<H', clx, i + 1)[0]
        if i >= len(clx) or clx[i] != 0x02:
            return ''
        lcb = struct.unpack_from('<I', clx, i + 1)[0]; plc = clx[i + 5:i + 5 + lcb]
        n = (lcb - 4) // 12
        cps = struct.unpack_from('<%dI' % (n + 1), plc, 0)
        out = []
        for k in range(n):
            fc = struct.unpack_from('<I', plc, 4 * (n + 1) + 8 * k + 2)[0]
            count = cps[k + 1] - cps[k]
            if fc & 0x40000000:
                off = (fc & 0x3FFFFFFF) // 2
                out.append(wd[off:off + count].decode('cp1252', errors='replace'))
            else:
                out.append(wd[fc:fc + 2 * count].decode('utf-16-le', errors='replace'))
    t = ''.join(out)
    t = re.sub(r'\x13[^\x13\x14\x15]*\x14?', '', t).replace('\x15', '')   # field codes: keep the shown result only
    t = t.replace('\r', '\n').replace('\x07', '\t').replace('\x0b', '\n').replace('\x0c', '\n')
    return re.sub(r'[\x00-\x08\x0e-\x1f]', '', t)


def read_csv(path):
    return read_text_file(path)


READERS = {
    'pdf': read_pdf, 'docx': read_docx, 'docm': read_docx, 'doc': read_doc, 'odt': read_odf, 'ods': read_odf, 'odp': read_odf,
    'rtf': read_rtf, 'xlsx': read_xlsx, 'xlsm': read_xlsx, 'csv': read_csv, 'tsv': read_csv,
    'pptx': read_pptx, 'ppsx': read_pptx, 'txt': read_text_file, 'md': read_text_file, 'markdown': read_text_file,
    'text': read_text_file, 'log': read_text_file, 'html': read_html, 'htm': read_html, 'eml': read_eml, 'msg': read_msg,
}


def extract(path, ext):
    """-> cleaned text ('' when unreadable). Raises nothing."""
    fn = READERS.get(ext)
    if not fn:
        return ''
    try:
        t = fn(path) or ''
    except Exception:
        return ''
    t = t.replace('\x00', '')
    t = re.sub(r'[ \t\u00a0]+', ' ', t)
    t = re.sub(r'\n\s*\n\s*\n+', '\n\n', t)
    return t.strip()[:MAX_CHARS]


WORD_RE = re.compile(r"[^\W\d_][\w'’-]*", re.UNICODE)


def meaningful_words(text):
    return [w for w in WORD_RE.findall(text) if len(w) > 1]


def summary_of(text, name='', n=170):
    """A short, honest summary: the first real sentences of the document (extractive, nothing invented)."""
    lines = [l.strip(' #*-\t') for l in text.splitlines()]
    lines = [l for l in lines if len(meaningful_words(l)) >= 3 and not re.match(r'(?i)^(subject|from|to|date):', l)]
    s = ' '.join(lines)
    if not s:
        s = ' '.join(text.split())
    s = ' '.join(s.split())
    return (s[:n].rsplit(' ', 1)[0] + '...') if len(s) > n else s
