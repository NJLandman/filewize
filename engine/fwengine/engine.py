"""The background reader. Phase 1 lists every file (names are searchable at once), phase 2 reads the words
inside documents, phase 3 fingerprints content of same-size files (exact duplicates), phase 4 builds meaning
fingerprints. It runs at low priority, pauses on a low battery, and re-checks folders for changes."""
import hashlib, json, os, sys, threading, time
import numpy as np
from . import db as dbm, extract, scan
from .embed import Embedder, chunk_text

IS_WIN = sys.platform == 'win32'
RESCAN_SECONDS = 300


def _now():
    return time.strftime('%Y-%m-%dT%H:%M:%S')


def set_low_priority_process():
    try:
        if IS_WIN:
            from .winapi import k32
            k32.SetPriorityClass(k32.GetCurrentProcess(), 0x4000)  # BELOW_NORMAL
        else:
            os.nice(5)
    except Exception:
        pass


def set_background_thread(on=True):
    """Windows background mode for the reading thread: lower CPU, disk and memory priority."""
    if not IS_WIN:
        return
    try:
        from .winapi import k32
        k32.SetThreadPriority(k32.GetCurrentThread(), 0x00010000 if on else 0x00020000)
    except Exception:
        pass


def battery_low():
    if not IS_WIN:
        return False
    try:
        import ctypes
        class SPS(ctypes.Structure):
            _fields_ = [('AC', ctypes.c_byte), ('Flag', ctypes.c_byte), ('Pct', ctypes.c_byte), ('Saver', ctypes.c_byte),
                        ('Life', ctypes.c_ulong), ('Full', ctypes.c_ulong)]
        s = SPS()
        if ctypes.windll.kernel32.GetSystemPowerStatus(ctypes.byref(s)):
            pct = s.Pct & 0xFF
            return s.AC == 0 and pct != 255 and pct < 25
    except Exception:
        pass
    return False


class Engine:
    def __init__(self, data_dir, model_dir, gentle=0.5):
        self.data_dir = data_dir
        os.makedirs(data_dir, exist_ok=True)
        self.cfg_path = os.path.join(data_dir, 'engine-config.json')
        self.db = dbm.Db(os.path.join(data_dir, 'index.db'))
        self.model_dir = model_dir
        self.gentle = gentle            # sleep this fraction of each batch's work time (0 = full speed, for tests)
        self.embedder = None
        self.embed_lock = threading.Lock()
        self.wake = threading.Event()
        self.stop = threading.Event()
        self.cfg = self.load_cfg()
        self.state = {'phase': 'starting', 'scanning': False, 'last_scan': None, 'first_read_done': self.db.meta_get('first_read_done') == '1',
                      'paused_reason': '', 'started': _now(), 'speed': {}}
        self.vec_cache = {'ver': -1, 'M': None, 'ids': None, 'n': None}
        self.vec_ver = 0; self.del_ver = 0
        self.need_scan = True
        self.cache_lock = threading.Lock()
        self.dupes = None   # set by server (dupes.DupeFinder)

    # ---------- settings written by the FileWize window ----------
    def load_cfg(self):
        cfg = {'roots': None, 'include_cloud': False, 'paused': False}
        try:
            with open(self.cfg_path, encoding='utf-8-sig') as f:
                cfg.update(json.load(f))
        except Exception:
            pass
        if cfg.get('roots') is None:          # no settings yet: Documents, Desktop, Downloads. An empty list means: read nothing.
            cfg['roots'] = [p for p in scan.known_folders().values()]
        roots = []
        for r in sorted({os.path.abspath(r) for r in cfg['roots'] if r}, key=len):
            if not any(os.path.normcase(r).startswith(os.path.normcase(p.rstrip('\\/')) + os.sep) for p in roots):
                roots.append(r)       # a folder inside another chosen folder is already covered
        cfg['roots'] = roots
        return cfg

    def reload(self):
        self.cfg = self.load_cfg(); self.need_scan = True; self.wake.set()

    def get_embedder(self):
        with self.embed_lock:
            if self.embedder is None and not self.state.get('meaning_error'):
                try:
                    self.embedder = Embedder(self.model_dir, threads=2)
                except Exception as ex:   # no model: name and text search still work, meaning search is off
                    self.state['meaning_error'] = 'Search by meaning is off: the model could not be loaded (%s).' % ex
                    self.log(self.state['meaning_error'])
            return self.embedder

    # ---------- progress ----------
    def counts(self):
        c = self.db.conn()
        r = c.execute("""SELECT COUNT(*) total,
            SUM(text_state<>0 OR ext NOT IN (%s)) text_done, SUM(ext IN (%s)) readable,
            SUM(vec_state=1) vec_done, SUM(vec_state=0 AND text_state=1) vec_wait, SUM(text_state=0) text_wait
            FROM files""" % (_q(extract.READABLE), _q(extract.READABLE))).fetchone()
        return {k: (r[k] or 0) for k in r.keys()}

    def status(self):
        s = dict(self.state); s.update(self.counts())
        s['roots'] = self.cfg['roots']; s['paused'] = bool(self.cfg.get('paused'))
        s['include_cloud'] = bool(self.cfg.get('include_cloud'))
        s['model'] = os.path.basename(self.model_dir)
        return s

    # ---------- phase 1: listing ----------
    def scan_all(self):
        c = self.db.conn()
        gen = int(self.db.meta_get('gen', '0')) + 1
        self.state['scanning'] = True; self.state['phase'] = 'listing'
        t0 = time.time(); seen = 0
        roots = self.cfg['roots']
        include_cloud = bool(self.cfg.get('include_cloud'))
        complete = []
        for root in roots:
            if not os.path.isdir(root):
                continue
            known = {r['path']: (r['id'], r['size'], r['mtime']) for r in c.execute('SELECT id,path,size,mtime FROM files WHERE root=?', (root,))}
            same, batch = [], 0
            for path, entry, st in scan.walk(root, include_cloud, stop=self.stop.is_set):
                seen += 1
                k = known.get(path)
                if k is None:
                    name = entry.name
                    ext = name.rsplit('.', 1)[-1].lower() if '.' in name else ''
                    readable = ext in extract.READABLE and st.st_size <= extract.MAX_BYTES and st.st_size > 0
                    c.execute("""INSERT INTO files(path,path_l,name,name_l,ext,kind,dir,root,size,mtime,gen,text_state,vec_state)
                                 VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
                                 ON CONFLICT(path) DO UPDATE SET gen=excluded.gen""",
                              (path, path.lower(), name, name.lower(), ext, extract.kind_of(ext), os.path.dirname(path), root,
                               st.st_size, st.st_mtime, gen, 0 if readable else 2, 0 if readable else 2))
                    batch += 1
                elif k[1] != st.st_size or abs(k[2] - st.st_mtime) > 0.001:
                    self.forget_content(k[0])
                    name = entry.name; ext = name.rsplit('.', 1)[-1].lower() if '.' in name else ''
                    readable = ext in extract.READABLE and st.st_size <= extract.MAX_BYTES and st.st_size > 0
                    c.execute('UPDATE files SET size=?,mtime=?,gen=?,text_state=?,vec_state=?,hash=NULL,hash_state=0,words=0,summary=\'\',docvec=NULL WHERE id=?',
                              (st.st_size, st.st_mtime, gen, 0 if readable else 2, 0 if readable else 2, k[0]))
                    batch += 1
                else:
                    same.append((gen, k[0]))
                if batch >= 400 or len(same) >= 5000:
                    c.executemany('UPDATE files SET gen=? WHERE id=?', same); same = []
                    c.commit(); batch = 0
            c.executemany('UPDATE files SET gen=? WHERE id=?', same); c.commit()
            if not self.stop.is_set():
                complete.append(root)
        # files that are gone (or folders no longer chosen)
        gone = [r[0] for r in c.execute('SELECT id FROM files WHERE gen<>? AND root IN (%s)' % _q(complete), (gen,))] if complete else []
        gone += [r[0] for r in c.execute('SELECT id FROM files WHERE root NOT IN (%s)' % _q(roots))] if roots else []
        for fid in gone:
            self.forget_id(fid, commit=False)
        c.commit()
        self.db.meta_set('gen', gen)
        self.state['scanning'] = False; self.state['last_scan'] = _now()
        self.state['speed']['list_files_per_s'] = round(seen / max(time.time() - t0, 1e-3))
        self.state['speed']['last_list_seconds'] = round(time.time() - t0, 2)
        self.need_scan = False

    def forget_content(self, fid):
        c = self.db.conn()
        c.execute('DELETE FROM fts WHERE rowid=?', (fid,))
        if c.execute('DELETE FROM chunks WHERE file_id=?', (fid,)).rowcount:
            self.del_ver += 1

    def forget_id(self, fid, commit=True):
        self.forget_content(fid)
        self.db.conn().execute('DELETE FROM files WHERE id=?', (fid,))
        if commit:
            self.db.conn().commit()

    def forget_path(self, path):
        r = self.db.conn().execute('SELECT id FROM files WHERE path=?', (path,)).fetchone()
        if r:
            self.forget_id(r[0])
            if self.dupes: self.dupes.invalidate()
        return bool(r)

    def refresh_path(self, path):
        """After FileWize changed a file (a merge): read it again straight away."""
        r = self.db.conn().execute('SELECT id FROM files WHERE path=?', (path,)).fetchone()
        if not r:
            return
        st = os.stat(path)
        self.forget_content(r[0])
        self.db.conn().execute("UPDATE files SET size=?,mtime=?,text_state=0,vec_state=0,hash=NULL,hash_state=0,words=0,summary='',docvec=NULL WHERE id=?",
                               (st.st_size, st.st_mtime, r[0]))
        self.db.conn().commit(); self.wake.set()
        if self.dupes: self.dupes.invalidate()

    # ---------- phase 2: words inside ----------
    def read_batch(self, n=8):
        c = self.db.conn()
        rows = c.execute('SELECT id,path,name,ext FROM files WHERE text_state=0 ORDER BY mtime DESC LIMIT ?', (n,)).fetchall()
        for r in rows:
            state, words, summary = 3, 0, ''
            try:
                st = os.stat(r['path'])
                if not self.cfg.get('include_cloud') and scan.is_cloud_only(st):
                    state = 2; text = ''
                else:
                    # mark it first (state 4 = being read): if the engine is stopped or stuck on this file,
                    # the next start records it as "could not read" instead of trying it again forever
                    c.execute('UPDATE files SET text_state=4 WHERE id=?', (r['id'],)); c.commit()
                    t0 = time.time()
                    text = extract.extract(r['path'], r['ext'])
                    state = 1 if text else 2
                    if time.time() - t0 > 30:
                        self.log('slow to read (%.0f s): %s' % (time.time() - t0, r['path']))
            except OSError:
                text = ''
            if text:
                words = len(extract.meaningful_words(text)); summary = extract.summary_of(text, r['name'])
                c.execute('DELETE FROM fts WHERE rowid=?', (r['id'],))
                c.execute('INSERT INTO fts(rowid,name,body) VALUES(?,?,?)', (r['id'], r['name'], text))
            c.execute('UPDATE files SET text_state=?,words=?,summary=?,vec_state=? WHERE id=?',
                      (state, words, summary, 0 if state == 1 else 2, r['id']))
        c.commit()
        return len(rows)

    # ---------- phase 3: content fingerprints for files that share a size ----------
    def hash_batch(self, n=16):
        c = self.db.conn()
        rows = c.execute("""SELECT id,path FROM files WHERE hash_state=0 AND size>0 AND
                           size IN (SELECT size FROM files WHERE size>0 GROUP BY size HAVING COUNT(*)>1) LIMIT ?""", (n,)).fetchall()
        for r in rows:
            h, state = None, 2
            try:
                b = hashlib.blake2b(digest_size=20)
                with open(r['path'], 'rb') as f:
                    while True:
                        blk = f.read(1 << 20)
                        if not blk: break
                        b.update(blk)
                        if self.stop.is_set(): raise OSError('stopping')
                h, state = b.hexdigest(), 1
            except OSError:
                pass
            c.execute('UPDATE files SET hash=?,hash_state=? WHERE id=?', (h, state, r['id']))
        c.commit()
        if rows and self.dupes: self.dupes.invalidate()
        return len(rows)

    # ---------- phase 4: meaning ----------
    def embed_batch(self, n=8):
        c = self.db.conn()
        rows = c.execute('SELECT f.id, f.name, t.body FROM files f JOIN fts t ON t.rowid=f.id WHERE f.vec_state=0 AND f.text_state=1 ORDER BY f.mtime DESC LIMIT ?', (n,)).fetchall()
        if not rows:
            return 0
        E = self.get_embedder()
        if E is None:
            return 0
        chunks = [chunk_text(r['name'], r['body']) for r in rows]
        flat = [x for cs in chunks for x in cs]
        t0 = time.time()
        V = E.passages(flat)
        dt = time.time() - t0
        sp = self.state['speed']
        sp['chunks'] = sp.get('chunks', 0) + len(flat); sp['embed_seconds'] = round(sp.get('embed_seconds', 0) + dt, 2)
        k = 0
        for r, cs in zip(rows, chunks):
            vs = V[k:k + len(cs)]; k += len(cs)
            c.execute('DELETE FROM chunks WHERE file_id=?', (r['id'],))
            c.executemany('INSERT INTO chunks(file_id,n,vec) VALUES(?,?,?)', [(r['id'], i, v.astype(np.float16).tobytes()) for i, v in enumerate(vs)])
            dv = vs.mean(0); dv /= max(np.linalg.norm(dv), 1e-9)
            c.execute('UPDATE files SET vec_state=1, docvec=? WHERE id=?', (dv.astype(np.float16).tobytes(), r['id']))
        c.commit()
        self.vec_ver += 1
        if self.dupes: self.dupes.invalidate()
        return len(rows)

    def vectors(self):
        """All chunk vectors in memory (float32), loaded incrementally."""
        with self.cache_lock:
            vc = self.vec_cache
            if vc['ver'] == (self.vec_ver, self.del_ver):
                return vc
            c = self.db.conn()
            if vc.get('del') != self.del_ver or vc['M'] is None:
                rows = c.execute('SELECT id,file_id,vec FROM chunks ORDER BY id').fetchall()
                vc['M'] = np.vstack([np.frombuffer(r[2], np.float16) for r in rows]).astype(np.float32) if rows else None
                vc['ids'] = np.array([r[1] for r in rows], np.int64); vc['last'] = rows[-1][0] if rows else 0
            else:
                rows = c.execute('SELECT id,file_id,vec FROM chunks WHERE id>? ORDER BY id', (vc['last'],)).fetchall()
                if rows:
                    add = np.vstack([np.frombuffer(r[2], np.float16) for r in rows]).astype(np.float32)
                    vc['M'] = add if vc['M'] is None else np.vstack([vc['M'], add])
                    vc['ids'] = np.concatenate([vc['ids'], np.array([r[1] for r in rows], np.int64)]); vc['last'] = rows[-1][0]
            vc['ver'] = (self.vec_ver, self.del_ver); vc['del'] = self.del_ver
            return vc

    # ---------- the loop ----------
    def recover_unfinished_reads(self):
        """Files left in state 4 were being read when the engine last stopped (closed, crashed or stuck).
        Record them as "could not read" so they are not tried again until they change."""
        c = self.db.conn()
        rows = c.execute('SELECT path FROM files WHERE text_state=4').fetchall()
        if rows:
            c.execute('UPDATE files SET text_state=3, vec_state=2 WHERE text_state=4'); c.commit()
            for r in rows[:20]:
                self.log('skipped (stopped while reading it last time): %s' % r['path'])
        return len(rows)

    def run(self):
        set_background_thread(True)
        last_scan = 0
        try:
            self.recover_unfinished_reads()
        except Exception as ex:
            self.log('recover: %r' % ex)
        while not self.stop.is_set():
            try:
                if self.need_scan or time.time() - last_scan > RESCAN_SECONDS:
                    self.scan_all(); last_scan = time.time()
                if self.cfg.get('paused'):
                    self.state['phase'] = 'paused'; self.state['paused_reason'] = 'You paused reading.'
                    self.wake.wait(5); self.wake.clear(); continue
                if battery_low():
                    self.state['phase'] = 'paused'; self.state['paused_reason'] = 'Battery is low, reading waits for the charger.'
                    self.wake.wait(60); self.wake.clear(); continue
                self.state['paused_reason'] = ''
                t0 = time.time()
                for phase, fn in (('reading', self.read_batch), ('duplicates', self.hash_batch), ('meaning', self.embed_batch)):
                    if fn():
                        self.state['phase'] = phase
                        break
                else:
                    if not self.state['first_read_done']:
                        self.state['first_read_done'] = True; self.db.meta_set('first_read_done', '1')
                        self.db.meta_set('first_read_finished', _now())
                    self.state['phase'] = 'up to date'
                    self.wake.wait(max(5, RESCAN_SECONDS - (time.time() - last_scan))); self.wake.clear()
                    continue
                if self.gentle:
                    time.sleep(min(2.0, (time.time() - t0) * self.gentle))
            except Exception as ex:   # never die: log and carry on
                self.log('loop: %r' % ex)
                self.stop.wait(5)

    def log(self, msg):
        try:
            with open(os.path.join(self.data_dir, 'engine-errors.log'), 'a', encoding='utf-8') as f:
                f.write(_now() + '  ' + msg + '\n')
        except Exception:
            pass


def _q(items):
    items = list(items)
    return ','.join("'" + str(x).replace("'", "''") + "'" for x in items) if items else "''"
