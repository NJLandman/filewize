"""python -m fwengine --data <folder> [--model <folder>] [--parent-pid N] [--gentle 0.5]"""
import argparse, os, sys, threading, time

def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser()
    ap.add_argument('--data', required=True)
    ap.add_argument('--model', default=os.path.join(os.path.dirname(here), 'model'))
    ap.add_argument('--parent-pid', type=int, default=0)
    ap.add_argument('--gentle', type=float, default=0.5)
    a = ap.parse_args()
    from . import engine as em, dupes, server
    if sys.stdout is None:          # pythonw: no console
        sys.stdout = sys.stderr = open(os.devnull, 'w')
    em.set_low_priority_process()
    eng = em.Engine(os.path.abspath(a.data), os.path.abspath(a.model), gentle=a.gentle)
    if not _single(eng.data_dir):
        return 0
    eng.dupes = dupes.DupeFinder(eng)
    srv, info = server.serve(eng)
    t = threading.Thread(target=eng.run, daemon=True, name='reader'); t.start()
    if a.parent_pid:
        threading.Thread(target=_watch_parent, args=(a.parent_pid, srv), daemon=True).start()
        srv.parent_pid = a.parent_pid
    try:
        srv.serve_forever(poll_interval=0.5)
    finally:
        eng.stop.set(); eng.wake.set(); t.join(10)
        try: os.remove(os.path.join(eng.data_dir, 'engine.json'))
        except OSError: pass
    return 0


_lock_handle = None
def _single(data_dir):
    """Only one engine per index folder."""
    global _lock_handle
    p = os.path.join(data_dir, 'engine.lock')
    _lock_handle = open(p, 'a+')
    try:
        if sys.platform == 'win32':
            import msvcrt; _lock_handle.seek(0); msvcrt.locking(_lock_handle.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl; fcntl.flock(_lock_handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return True
    except OSError:
        return False


def _alive(pid):
    if sys.platform == 'win32':
        from .winapi import k32
        h = k32.OpenProcess(0x00100000, False, pid)   # SYNCHRONIZE
        if not h:
            return False
        r = k32.WaitForSingleObject(h, 0); k32.CloseHandle(h)
        return r == 0x102   # WAIT_TIMEOUT = still running
    try:
        os.kill(pid, 0); return True
    except OSError:
        return False


def _watch_parent(pid, srv):
    """FileWize closed (or crashed): stop too, so nothing keeps running in the background.
    A FileWize window that took over (POST /adopt) becomes the one we follow."""
    while True:
        time.sleep(3)
        if _alive(pid):
            continue
        newer = [p for p in srv.adopt_list if p != pid]
        if newer and _alive(newer[-1]):
            pid = newer[-1]; continue
        srv.shutdown(); return


if __name__ == '__main__':
    sys.exit(main())
