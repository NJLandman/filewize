"""One search box, three ways of matching: the name, the words inside, and the meaning.
Name matches come first, then the rest ranked together (reciprocal rank fusion)."""
import os, re, time
import numpy as np
from . import extract
from .embed import chunk_text

STOP = set('a an and are as at be by for from has have i in is it its of on or that the this to was were will with '
           'about my our your me we you he she they them what which who when where how do did does can could would should '
           'en die van het is wat ek jy hy sy ons julle hulle om te vir met op in uit'.split())
KIND_GROUPS = {
    'documents': ['pdf', 'word', 'text', 'sheet', 'slides', 'email'],
    'pdf': ['pdf'], 'word': ['word'], 'sheet': ['sheet'], 'slides': ['slides'], 'text': ['text'], 'email': ['email'],
    'image': ['image'], 'other': ['other', 'video', 'audio', 'archive'],
}
MEANING_MIN = 0.60       # bge-small cosine; unrelated documents usually score 0.45-0.58
MEANING_SPREAD = 0.12    # also must be within this of the best meaning match


def _filters(f):
    where, args = [], []
    kinds = KIND_GROUPS.get((f or {}).get('type') or '', None)
    if kinds:
        where.append('kind IN (%s)' % ','.join('?' * len(kinds))); args += kinds
    days = (f or {}).get('days')
    if days:
        days = int(days)
        if days > 0:
            where.append('mtime >= ?'); args.append(time.time() - days * 86400)
        else:
            where.append('mtime < ?'); args.append(time.time() + days * 86400)   # negative = older than
    if (f or {}).get('min_size') is not None:
        where.append('size >= ?'); args.append(int(f['min_size']))
    if (f or {}).get('max_size') is not None:
        where.append('size < ?'); args.append(int(f['max_size']))
    loc = (f or {}).get('folder')
    if loc:
        p = os.path.abspath(loc).lower().rstrip('\\/') + os.sep
        where.append("substr(path_l,1,?) = ?"); args += [len(p), p]
    return (' AND '.join(where) or '1'), args


def _fts_query(words):
    terms = [w for w in words if w not in STOP and len(w) >= 2] or [w for w in words if len(w) >= 2]
    if not terms:
        return None
    return ' AND '.join('"%s"*' % w.replace('"', '') for w in terms)


def _row(r):
    return {'id': r['id'], 'path': r['path'], 'name': r['name'], 'dir': r['dir'], 'ext': r['ext'], 'kind': r['kind'],
            'size': r['size'], 'mtime': r['mtime'], 'summary': r['summary'], 'root': r['root']}


def search(engine, q, filters=None, limit=150, meaning=True):
    t0 = time.time()
    c = engine.db.conn()
    q = (q or '').strip()
    fw, fa = _filters(filters)
    cols = 'id,path,name,dir,ext,kind,size,mtime,summary,root'
    words = [w for w in re.split(r'\s+', q.lower()) if w]
    hits = {}
    if not words:   # no words: just the filters, newest first (handy for "PDFs from last week")
        if not filters or not any(filters.get(k) for k in ('type', 'days', 'min_size', 'max_size', 'folder')):
            return {'results': [], 'ms': 0, 'meaning_ready': False}
        for r in c.execute(f'SELECT {cols} FROM files WHERE {fw} ORDER BY mtime DESC LIMIT ?', fa + [limit]):
            d = _row(r); d['match'] = ['filter']; d['snippet'] = ''; hits[d['id']] = d
        return {'results': list(hits.values()), 'ms': round((time.time() - t0) * 1000), 'meaning_ready': False}

    # 1) name: every word appears in the file name
    nw = ' AND '.join(['name_l LIKE ? ESCAPE \'\\\''] * len(words))
    na = ['%' + w.replace('\\', '\\\\').replace('%', '\\%').replace('_', '\\_') + '%' for w in words]
    for r in c.execute(f'SELECT {cols} FROM files WHERE {nw} AND {fw} ORDER BY mtime DESC LIMIT 300', na + fa):
        d = _row(r); d['match'] = ['name']; d['snippet'] = ''; d['score'] = 1000.0; hits[d['id']] = d

    # 2) words inside (FTS5, every word, prefixes allowed)
    fq = _fts_query(words)
    text_rank = []
    if fq:
        try:
            rows = c.execute(f"""SELECT f.id,f.path,f.name,f.dir,f.ext,f.kind,f.size,f.mtime,f.summary,f.root,
                                 snippet(fts,1,'[[',']]',' ... ',14) snip
                                 FROM fts JOIN files f ON f.id=fts.rowid WHERE fts MATCH ? AND {fw.replace('kind', 'f.kind').replace('mtime', 'f.mtime').replace('size', 'f.size').replace('path_l', 'f.path_l')}
                                 ORDER BY bm25(fts, 3.0, 1.0) LIMIT 300""", [fq] + fa).fetchall()
        except Exception:
            rows = []
        for i, r in enumerate(rows):
            text_rank.append(r['id'])
            d = hits.get(r['id']) or dict(_row(r), match=[], snippet='', score=0.0)
            d['match'].append('text'); d['snippet'] = r['snip']; d['score'] += 1.0 / (10 + i)
            hits[r['id']] = d

    # 3) meaning (needs at least one finished fingerprint)
    meaning_ready = False
    if meaning and len(q) >= 3:
        vc = engine.vectors()
        E = engine.get_embedder() if vc['M'] is not None and len(vc['ids']) else None
        if E is not None:
            meaning_ready = True
            qv = E.query(q)
            s = vc['M'] @ qv
            ids = vc['ids']
            order = np.argsort(-s)
            best, best_chunk, seen = {}, {}, []
            for j in order[:2000]:
                fid = int(ids[j])
                if fid in best:
                    continue
                best[fid] = float(s[j]); best_chunk[fid] = j; seen.append(fid)
                if len(seen) >= 60:
                    break
            if seen:
                top = best[seen[0]]
                keep = [fid for fid in seen if best[fid] >= MEANING_MIN and best[fid] >= top - MEANING_SPREAD]
                if keep:
                    rows = {r['id']: r for r in c.execute(f'SELECT {cols} FROM files WHERE id IN (%s) AND {fw}' % ','.join('?' * len(keep)), keep + fa)}
                    rank = 0
                    for fid in keep:
                        r = rows.get(fid)
                        if not r:
                            continue
                        d = hits.get(fid) or dict(_row(r), match=[], snippet='', score=0.0)
                        d['match'].append('meaning'); d['meaning'] = round(best[fid], 3)
                        d['score'] += 1.0 / (10 + rank); rank += 1
                        if not d['snippet']:
                            d['snippet'] = _meaning_snippet(engine, fid, best_chunk[fid], vc)
                        hits[fid] = d
    res = sorted(hits.values(), key=lambda d: (-d['score'], -d['mtime']))[:limit]
    for d in res:
        d.pop('score', None)
    return {'results': res, 'ms': round((time.time() - t0) * 1000), 'meaning_ready': meaning_ready}


def _meaning_snippet(engine, fid, j, vc):
    """The part of the document that matched (the chunk), shortened."""
    ids = vc['ids']
    start = j
    while start > 0 and ids[start - 1] == ids[j]:
        start -= 1
    n = j - start
    r = engine.db.conn().execute('SELECT f.name, t.body FROM files f JOIN fts t ON t.rowid=f.id WHERE f.id=?', (fid,)).fetchone()
    if not r:
        return ''
    cs = chunk_text(r['name'], r['body'])
    t = cs[n] if n < len(cs) else cs[0]
    if n == 0:
        t = t.split('. ', 1)[-1]
    t = ' '.join(t.split())
    return (t[:220].rsplit(' ', 1)[0] + ' ...') if len(t) > 220 else t


def preview(engine, path, related_n=6):
    c = engine.db.conn()
    r = c.execute('SELECT f.*, t.body FROM files f LEFT JOIN fts t ON t.rowid=f.id WHERE f.path=?', (path,)).fetchone()
    if not r:
        return {'found': False}
    body = r['body'] or ''
    out = {'found': True, 'path': r['path'], 'name': r['name'], 'size': r['size'], 'mtime': r['mtime'], 'kind': r['kind'],
           'words': r['words'], 'summary': r['summary'], 'text': body[:6000], 'more': len(body) > 6000,
           'text_state': r['text_state'], 'related': related(engine, r['id'], r['docvec'], r['hash'], related_n)}
    return out


RELATED_MIN = 0.72


def related(engine, fid, docvec, h, n=6):
    """Documents that share content or topics: closest meaning fingerprints (exact copies left out)."""
    if not docvec:
        return []
    c = engine.db.conn()
    v = np.frombuffer(docvec, np.float16).astype(np.float32)
    rows = c.execute('SELECT id,path,name,dir,kind,size,mtime,summary,hash,docvec FROM files WHERE docvec IS NOT NULL AND id<>?', (fid,)).fetchall()
    if not rows:
        return []
    M = np.vstack([np.frombuffer(x['docvec'], np.float16) for x in rows]).astype(np.float32)
    s = M @ v
    out = []
    for j in np.argsort(-s)[:n * 3]:
        x = rows[int(j)]
        if s[j] < RELATED_MIN:
            break
        if h and x['hash'] == h:
            continue
        out.append({'path': x['path'], 'name': x['name'], 'dir': x['dir'], 'kind': x['kind'], 'similarity': round(float(s[j]), 3),
                    'mtime': x['mtime']})
        if len(out) >= n:
            break
    return out
