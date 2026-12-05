"""Merging two near-duplicate PLAIN-TEXT notes (.txt, .md). Word, PDF, spreadsheets, pictures: never.
The richer file (more real words) is the target. Paragraphs found only in the thinner file are folded
in after the paragraph they followed in the thinner file (or at the end). Nothing is written until
apply() is called with the token from preview(), and the target is backed up first."""
import difflib, hashlib, os, re, shutil, time
from . import extract

SAME_PARA = 0.85


def _read(path):
    with open(path, 'rb') as f:
        raw = f.read()
    text, enc, bom = extract.decode_bytes(raw)
    nl = '\r\n' if '\r\n' in text else '\n'
    return text.replace('\r\n', '\n'), enc, bom, nl, raw


def _blocks(text):
    """Paragraphs (blank-line separated). A file with no blank lines is split into lines."""
    t = text.strip('\n')
    parts = re.split(r'\n\s*\n', t) if re.search(r'\n\s*\n', t) else t.split('\n')
    return [p.strip('\n') for p in parts if p.strip()]


def _norm(p):
    p = re.sub(r'^[\s#>*\-+\d.)]+', '', p.lower())
    return ' '.join(extract.WORD_RE.findall(p))


def _richness(text):
    w = extract.meaningful_words(text)
    return (len(w), len(set(x.lower() for x in w)), len(text))


def _stamp(path):
    st = os.stat(path)
    with open(path, 'rb') as f:
        h = hashlib.blake2b(f.read(), digest_size=16).hexdigest()
    return f'{st.st_size}:{st.st_mtime_ns}:{h}'


def check(a, b):
    ea = os.path.splitext(a)[1].lstrip('.').lower(); eb = os.path.splitext(b)[1].lstrip('.').lower()
    if ea not in extract.MERGEABLE or eb not in extract.MERGEABLE:
        return 'Merge works on plain-text notes (.txt and .md) only for now. Word, PDF, spreadsheet and picture files can be kept or deleted, but not merged, because merging them would lose their layout.'
    if os.path.normcase(os.path.abspath(a)) == os.path.normcase(os.path.abspath(b)):
        return 'That is the same file twice.'
    for p in (a, b):
        if not os.path.isfile(p):
            return f'{os.path.basename(p)} is not there any more.'
        if os.path.getsize(p) > 5 * 1024 * 1024:
            return f'{os.path.basename(p)} is too big to merge safely (over 5 MB).'
    return None


def preview(a, b, target=None):
    why = check(a, b)
    if why:
        return {'ok': False, 'reason': why}
    ta, *_ = _read(a); tb, *_ = _read(b)
    if target is None:
        target = a if _richness(ta) >= _richness(tb) else b
    elif os.path.normcase(os.path.abspath(target)) not in (os.path.normcase(os.path.abspath(a)), os.path.normcase(os.path.abspath(b))):
        return {'ok': False, 'reason': 'The target must be one of the two files.'}
    thin = b if target == a else a
    rich_text, enc, bom, nl, _ = _read(target)
    thin_text, *_ = _read(thin)
    rb = _blocks(rich_text); tb_ = _blocks(thin_text)
    rn = [_norm(x) for x in rb]
    rich_set = set(rn)

    def match(p):
        n = _norm(p)
        if not n:
            return -2
        if n in rich_set:
            return rn.index(n)
        best, bi = 0.0, -1
        for i, r in enumerate(rn):
            if r and abs(len(r) - len(n)) < max(len(r), len(n)) * 0.5:
                q = difflib.SequenceMatcher(None, n, r, autojunk=False).ratio()
                if q > best: best, bi = q, i
        return bi if best >= SAME_PARA else -1

    # where each unique thin paragraph goes: after the rich paragraph matching its nearest earlier neighbour
    inserts = {}      # rich index (-1 = before first) -> [paragraphs]
    end = []
    anchor = None
    for p in tb_:
        m = match(p)
        if m >= 0:
            anchor = m; continue
        if m == -2:
            continue
        if anchor is None:
            end.append(p)       # nothing before it was shared: put it at the end, not above the title
        else:
            inserts.setdefault(anchor, []).append(p)
    added = sum(len(v) for v in inserts.values()) + len(end)
    segs = []
    for i, p in enumerate(rb):
        segs.append({'text': p, 'added': False})
        for x in inserts.get(i, []):
            segs.append({'text': x, 'added': True})
    for x in end:
        segs.append({'text': x, 'added': True})
    sep = '\n\n' if re.search(r'\n\s*\n', rich_text.strip('\n')) else '\n'
    merged = sep.join(s['text'] for s in segs) + ('\n' if rich_text.endswith('\n') else '')
    token = hashlib.blake2b((_stamp(target) + '|' + _stamp(thin) + '|' + merged).encode('utf-8'), digest_size=16).hexdigest()
    rw, tw = _richness(rich_text)[0], _richness(thin_text)[0]
    return {'ok': True, 'target': target, 'thin': thin, 'segments': segs, 'added': added, 'merged': merged,
            'target_words': rw, 'thin_words': tw, 'encoding': enc, 'token': token,
            'note': 'Plain-text merge: paragraphs that are only in the thinner file are added to the richer one. Nothing is reworded or removed.'}


def apply(a, b, target, token, backup_dir):
    p = preview(a, b, target)
    if not p.get('ok'):
        return p
    if p['token'] != token:
        return {'ok': False, 'reason': 'One of the files changed after the preview. Nothing was written. Look at the preview again.'}
    if p['added'] == 0:
        return {'ok': False, 'reason': 'The thinner file has nothing that is not already in the richer one. Nothing was written.'}
    target = p['target']
    _, enc, bom, nl, raw = _read(target)
    stamp = time.strftime('%Y%m%d-%H%M%S')
    bdir = os.path.join(backup_dir, stamp)
    os.makedirs(bdir, exist_ok=True)
    backup = os.path.join(bdir, os.path.basename(target))
    shutil.copy2(target, backup)                         # backup first, byte for byte
    text = p['merged'].replace('\n', nl)
    try:
        data = bom + text.encode(enc)
    except UnicodeEncodeError:            # e.g. an old Windows-1252 note gets characters it cannot hold: keep them, use UTF-8
        data = b'\xef\xbb\xbf' + text.encode('utf-8'); enc = 'utf-8 (changed from ' + enc + ')'
    tmp = target + '.filewize-merge.tmp'
    with open(tmp, 'wb') as f:
        f.write(data)
    os.replace(tmp, target)                              # the target keeps its name and folder
    with open(os.path.join(bdir, 'merge-info.txt'), 'w', encoding='utf-8') as f:
        f.write(f'Merged {time.strftime("%Y-%m-%d %H:%M:%S")}\nTarget: {target}\nFolded in from: {p["thin"]}\nBackup of the target before merging: {backup}\nParagraphs added: {p["added"]}\n')
    return {'ok': True, 'target': target, 'thin': p['thin'], 'backup': backup, 'added': p['added'], 'encoding': enc}
