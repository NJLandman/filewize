"""Finding files: which folders to read, what to leave out (system folders, online-only OneDrive files)."""
import os, sys, stat

IS_WIN = sys.platform == 'win32'
# FILE_ATTRIBUTE_*: hidden, system, offline, recall-on-open, recall-on-data-access (OneDrive "online-only"), reparse point
A_HIDDEN, A_SYSTEM, A_REPARSE = 0x2, 0x4, 0x400
A_CLOUD = 0x1000 | 0x40000 | 0x400000

SKIP_DIR_NAMES = {'appdata', '$recycle.bin', 'system volume information', 'node_modules', '.git', '.svn', '.hg',
                  '__pycache__', '.venv', 'venv', '.cache', '.vs', '.idea', '$windows.~bt', '$windows.~ws',
                  '$winreagent', 'filewize-index'}   # the real Windows / Program Files folders are skipped by path (system_roots)
SKIP_FILE_EXT = {'tmp', 'temp', 'crdownload', 'part', 'partial', 'download', 'lnk', 'url', 'ini', 'sys', 'dll',
                 'pyc', 'lock', 'db-wal', 'db-shm', 'opdownload', 'aria2'}
SKIP_FILE_NAMES = {'desktop.ini', 'thumbs.db', 'ntuser.dat', '.ds_store'}


def system_roots():
    """Folders that are never read, even if a user adds a parent folder."""
    out = set()
    for var in ('WINDIR', 'SystemRoot', 'ProgramFiles', 'ProgramFiles(x86)', 'ProgramW6432', 'ProgramData', 'APPDATA', 'LOCALAPPDATA'):
        v = os.environ.get(var)
        if v:
            out.add(os.path.normcase(os.path.abspath(v)))
    return out


def known_folders():
    """Documents, Desktop and Downloads (the real ones, also when Windows has moved them into OneDrive)."""
    home = os.path.expanduser('~')
    res = {'Documents': os.path.join(home, 'Documents'), 'Desktop': os.path.join(home, 'Desktop'), 'Downloads': os.path.join(home, 'Downloads')}
    if IS_WIN:
        try:
            import ctypes, uuid
            from ctypes import wintypes
            ids = {'Documents': '{FDD39AD0-238F-46AF-ADB4-6C85480369C7}', 'Desktop': '{B4BFCC3A-DB2C-424C-B029-7FE99A87C641}',
                   'Downloads': '{374DE290-123F-4565-9164-39C4925E467B}'}
            for k, g in ids.items():
                buf = ctypes.c_wchar_p()
                gb = (ctypes.c_byte * 16).from_buffer_copy(uuid.UUID(g).bytes_le)
                if ctypes.windll.shell32.SHGetKnownFolderPath(ctypes.byref(gb), 0, None, ctypes.byref(buf)) == 0:
                    res[k] = buf.value; ctypes.windll.ole32.CoTaskMemFree(buf)
        except Exception:
            pass
    return res


def is_cloud_only(st):
    return bool(getattr(st, 'st_file_attributes', 0) & A_CLOUD)


def walk(root, include_cloud=False, stop=None):
    """Yields (path, DirEntry, stat) for every file worth listing under root. Never opens a file,
    so online-only OneDrive files are not downloaded. Skips hidden/system folders and links."""
    sysroots = system_roots()
    stack = [root]
    while stack:
        if stop is not None and stop():
            return
        d = stack.pop()
        try:
            it = os.scandir(d)
        except OSError:
            continue
        with it:
            for e in it:
                try:
                    st = e.stat(follow_symlinks=False)
                except OSError:
                    continue
                attrs = getattr(st, 'st_file_attributes', 0)
                name_l = e.name.lower()
                if e.is_dir(follow_symlinks=False):
                    if attrs & (A_HIDDEN | A_SYSTEM | A_REPARSE) or name_l in SKIP_DIR_NAMES or name_l.startswith('.'):
                        continue
                    if os.path.normcase(os.path.abspath(e.path)) in sysroots:
                        continue
                    stack.append(e.path)
                    continue
                if not stat.S_ISREG(st.st_mode):
                    continue
                if attrs & (A_HIDDEN | A_SYSTEM) or name_l in SKIP_FILE_NAMES or name_l.startswith('~$') or name_l.startswith('.'):
                    continue
                ext = name_l.rsplit('.', 1)[-1] if '.' in name_l else ''
                if ext in SKIP_FILE_EXT:
                    continue
                if not include_cloud and attrs & A_CLOUD:
                    continue
                yield e.path, e, st
