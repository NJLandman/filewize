"""Cleanup lists only: same filename in more than one folder, very large files, empty folders.
These endpoints never move, rename or delete anything. The window may offer a Recycle Bin
step later, but only after the user confirms."""
import os
from . import scan

LARGE_MIN = 50 * 1024 * 1024   # 50 MB
LARGE_LIMIT = 200
SAME_NAME_LIMIT = 300
EMPTY_LIMIT = 500


def _file(r):
    return {
        'id': r['id'], 'path': r['path'], 'name': r['name'], 'dir': r['dir'], 'ext': r['ext'],
        'kind': r['kind'], 'size': r['size'], 'mtime': r['mtime'], 'summary': r['summary'], 'words': r['words'],
    }


def same_name(engine):
    """Groups where the same file name sits in two or more folders (content may differ)."""
    c = engine.db.conn()
    groups, total = [], 0
    for g in c.execute('SELECT name_l, COUNT(*) n FROM files GROUP BY name_l HAVING n > 1'):
        rows = c.execute('SELECT * FROM files WHERE name_l=? ORDER BY dir, name', (g['name_l'],)).fetchall()
        files = [_file(r) for r in rows if os.path.exists(r['path'])]
        dirs = {f['dir'] for f in files}
        if len(dirs) < 2:
            continue
        total += 1
        if len(groups) < SAME_NAME_LIMIT:
            groups.append({
                'key': 'sn:' + g['name_l'],
                'name': files[0]['name'],
                'files': files,
                'folders': len(dirs),
            })
    groups.sort(key=lambda x: (-len(x['files']), x['name'].lower()))
    return {'groups': groups, 'total': total}


def large_files(engine, min_size=LARGE_MIN, limit=LARGE_LIMIT):
    """Biggest files in the index (default: 50 MB and up). Listed so the user can open the folder."""
    try:
        min_size = int(min_size)
    except (TypeError, ValueError):
        min_size = LARGE_MIN
    try:
        limit = max(1, min(1000, int(limit)))
    except (TypeError, ValueError):
        limit = LARGE_LIMIT
    if min_size < 0:
        min_size = LARGE_MIN
    c = engine.db.conn()
    files = []
    for r in c.execute('SELECT * FROM files WHERE size >= ? ORDER BY size DESC LIMIT ?', (min_size, limit)):
        if os.path.exists(r['path']):
            files.append(_file(r))
    return {'files': files, 'min_size': min_size, 'limit': limit}


def _is_junk_file_name(name_l):
    """Names we ignore for emptiness (desktop.ini and similar). Not about cloud or document type."""
    if name_l in scan.SKIP_FILE_NAMES or name_l.startswith('~$') or name_l.startswith('.'):
        return True
    return False


def empty_folders(engine):
    """Folders under the search roots that contain nothing the user would see as content.
    Walks the disk. A folder with OneDrive online-only (cloud) files is NOT empty — those
    placeholders count as real contents, even when include_cloud is false for search indexing.
    Any visible non-directory entry that is not a junk name counts; we do not require the
    file to match indexed document types. Skips the same hidden/system dir names the reader skips."""
    roots = list(engine.cfg.get('roots') or [])
    # include_cloud is intentionally NOT used here: cloud skip is for indexing only.
    found, seen = [], set()
    sysroots = scan.system_roots()

    def skip_dir(name_l, path, attrs=0):
        if attrs & (scan.A_HIDDEN | scan.A_SYSTEM | scan.A_REPARSE):
            return True
        if name_l in scan.SKIP_DIR_NAMES or name_l.startswith('.'):
            return True
        if os.path.normcase(os.path.abspath(path)) in sysroots:
            return True
        return False

    for root in roots:
        if not os.path.isdir(root):
            continue
        stack = [root]
        while stack and len(found) < EMPTY_LIMIT:
            d = stack.pop()
            try:
                entries = list(os.scandir(d))
            except OSError:
                continue
            children, subdirs = [], []
            for e in entries:
                try:
                    st = e.stat(follow_symlinks=False)
                except OSError:
                    continue
                attrs = getattr(st, 'st_file_attributes', 0)
                name_l = e.name.lower()
                if e.is_dir(follow_symlinks=False):
                    if skip_dir(name_l, e.path, attrs):
                        continue
                    subdirs.append(e.path)
                    children.append(e)
                else:
                    # Visible non-directory entry = content. Cloud/online-only placeholders count.
                    # Do not require indexed document types; do not skip A_CLOUD here.
                    if attrs & (scan.A_HIDDEN | scan.A_SYSTEM):
                        continue
                    if _is_junk_file_name(name_l):
                        continue
                    children.append(e)
            if not children:
                key = os.path.normcase(os.path.abspath(d))
                if key not in seen and os.path.normcase(os.path.abspath(d)) != os.path.normcase(os.path.abspath(root)):
                    # do not list the search root itself even if somehow empty
                    seen.add(key)
                    found.append({'path': d, 'name': os.path.basename(d) or d, 'parent': os.path.dirname(d)})
            else:
                stack.extend(subdirs)
    found.sort(key=lambda x: x['path'].lower())
    return {'folders': found, 'total': len(found)}
