"""Unit test: a folder whose only files have cloud/online-only attrs is NOT empty.
Runs without Windows: monkeypatches DirEntry.stat to inject A_CLOUD bits.
Also checks that a plain PDF (any visible non-junk file) counts as content.
Usage: python3 test_empty_folders_cloud.py
"""
import os, sys, tempfile, types

HERE = os.path.dirname(os.path.abspath(__file__))
ENG = os.path.join(HERE, '..', 'engine')
sys.path.insert(0, ENG)

from fwengine import cleanup, scan  # noqa: E402


class FakeEngine:
    def __init__(self, roots, include_cloud=False):
        self.cfg = {'roots': list(roots), 'include_cloud': include_cloud}


class AttrStat:
    def __init__(self, real, cloud=False, hidden=False):
        self._real = real
        self.st_mode = real.st_mode
        attrs = getattr(real, 'st_file_attributes', 0) or 0
        if cloud:
            attrs |= scan.A_CLOUD
        if hidden:
            attrs |= scan.A_HIDDEN
        self.st_file_attributes = attrs


def _patch_scandir_cloud(folder, cloud_names):
    """Wrap os.scandir so named files under folder report A_CLOUD."""
    real_scandir = os.scandir
    cloud_set = {os.path.normcase(os.path.join(folder, n)) for n in cloud_names}

    class WrappedEntry:
        def __init__(self, e):
            self._e = e
            self.name = e.name
            self.path = e.path

        def is_dir(self, follow_symlinks=False):
            return self._e.is_dir(follow_symlinks=follow_symlinks)

        def is_file(self, follow_symlinks=False):
            return self._e.is_file(follow_symlinks=follow_symlinks)

        def stat(self, follow_symlinks=False):
            st = self._e.stat(follow_symlinks=follow_symlinks)
            if os.path.normcase(self.path) in cloud_set:
                return AttrStat(st, cloud=True)
            return st

    class WrappedIt:
        def __init__(self, it, path):
            self._it = it
            self._path = path

        def __iter__(self):
            for e in self._it:
                yield WrappedEntry(e)

        def __enter__(self):
            return self

        def __exit__(self, *a):
            close = getattr(self._it, 'close', None)
            if close:
                close()

    def fake_scandir(path):
        it = real_scandir(path)
        # list() in empty_folders consumes immediately; wrapping is enough
        return [WrappedEntry(e) for e in it]

    return fake_scandir, real_scandir


def main():
    ok = fail = 0

    def check(name, cond, extra=''):
        nonlocal ok, fail
        if cond:
            ok += 1
            print('  ok  ', name)
        else:
            fail += 1
            print('  FAIL', name, extra)

    with tempfile.TemporaryDirectory(prefix='fw-empty-cloud-') as root:
        empty = os.path.join(root, 'TrulyEmpty')
        clouded = os.path.join(root, 'CloudOnlyDocs')
        with_pdf = os.path.join(root, 'HasPdf')
        junk_only = os.path.join(root, 'JunkOnly')
        os.makedirs(empty)
        os.makedirs(clouded)
        os.makedirs(with_pdf)
        os.makedirs(junk_only)
        open(os.path.join(clouded, 'memo.pdf'), 'wb').write(b'%PDF-1.4 cloud placeholder')
        open(os.path.join(with_pdf, 'local.pdf'), 'wb').write(b'%PDF-1.4 local')
        open(os.path.join(junk_only, 'desktop.ini'), 'w').write('[.ShellClassInfo]')
        # also a .tmp — should now count as content (not junk name)
        tmp_only = os.path.join(root, 'TmpOnly')
        os.makedirs(tmp_only)
        open(os.path.join(tmp_only, 'scratch.tmp'), 'w').write('x')

        eng = FakeEngine([root], include_cloud=False)

        # Without cloud patch: clouded has a real file so should not be listed
        r = cleanup.empty_folders(eng)
        basenames = {f['name'] for f in r['folders']}
        check('TrulyEmpty listed', 'TrulyEmpty' in basenames, basenames)
        check('CloudOnlyDocs not listed when file is normal', 'CloudOnlyDocs' not in basenames, basenames)
        check('HasPdf not listed', 'HasPdf' not in basenames, basenames)
        check('JunkOnly listed (desktop.ini ignored)', 'JunkOnly' in basenames, basenames)
        check('TmpOnly not listed (.tmp counts as content)', 'TmpOnly' not in basenames, basenames)

        # With cloud attrs injected and include_cloud False: still must NOT list CloudOnlyDocs
        fake_scandir, real_scandir = _patch_scandir_cloud(clouded, ['memo.pdf'])
        os.scandir = fake_scandir
        try:
            r2 = cleanup.empty_folders(eng)
        finally:
            os.scandir = real_scandir
        basenames2 = {f['name'] for f in r2['folders']}
        check('cloud placeholder still counts as content (include_cloud false)',
              'CloudOnlyDocs' not in basenames2, basenames2)
        check('TrulyEmpty still listed after cloud patch', 'TrulyEmpty' in basenames2, basenames2)

        # Same with include_cloud True — still not empty
        eng_on = FakeEngine([root], include_cloud=True)
        os.scandir = fake_scandir
        try:
            r3 = cleanup.empty_folders(eng_on)
        finally:
            os.scandir = real_scandir
        basenames3 = {f['name'] for f in r3['folders']}
        check('cloud placeholder counts when include_cloud true too',
              'CloudOnlyDocs' not in basenames3, basenames3)

    print('RESULT %d ok, %d failed' % (ok, fail))
    return 1 if fail else 0


if __name__ == '__main__':
    sys.exit(main())
