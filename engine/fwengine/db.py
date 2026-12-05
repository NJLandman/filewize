"""The local index: one SQLite file (WAL mode, FTS5 for words inside, float16 vectors for meaning)."""
import sqlite3, threading

SCHEMA = """
PRAGMA journal_mode=WAL;
CREATE TABLE IF NOT EXISTS files(
  id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, path_l TEXT NOT NULL, name TEXT NOT NULL, name_l TEXT NOT NULL,
  ext TEXT NOT NULL, kind TEXT NOT NULL, dir TEXT NOT NULL, root TEXT NOT NULL, size INTEGER NOT NULL, mtime REAL NOT NULL,
  gen INTEGER NOT NULL DEFAULT 0,
  text_state INTEGER NOT NULL DEFAULT 0,   -- 0 waiting, 1 read, 2 nothing to read, 3 could not read, 4 being read now
  words INTEGER NOT NULL DEFAULT 0, summary TEXT NOT NULL DEFAULT '',
  hash TEXT, hash_state INTEGER NOT NULL DEFAULT 0,  -- 0 not needed yet, 1 done, 2 failed
  vec_state INTEGER NOT NULL DEFAULT 0,    -- 0 waiting, 1 done, 2 not needed
  docvec BLOB);
CREATE INDEX IF NOT EXISTS ix_files_size ON files(size);
CREATE INDEX IF NOT EXISTS ix_files_text ON files(text_state);
CREATE INDEX IF NOT EXISTS ix_files_vec ON files(vec_state);
CREATE INDEX IF NOT EXISTS ix_files_hash ON files(hash);
CREATE INDEX IF NOT EXISTS ix_files_root ON files(root);
CREATE VIRTUAL TABLE IF NOT EXISTS fts USING fts5(name, body, tokenize="unicode61 remove_diacritics 2", prefix='2 3');
CREATE TABLE IF NOT EXISTS chunks(id INTEGER PRIMARY KEY, file_id INTEGER NOT NULL, n INTEGER NOT NULL, vec BLOB NOT NULL);
CREATE INDEX IF NOT EXISTS ix_chunks_file ON chunks(file_id);
CREATE TABLE IF NOT EXISTS keep_both(key TEXT PRIMARY KEY, created TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT);
"""


class Db:
    def __init__(self, path):
        self.path = path
        self.local = threading.local()
        c = self.conn()
        c.executescript(SCHEMA)
        c.commit()

    def conn(self):
        c = getattr(self.local, 'c', None)
        if c is None:
            c = sqlite3.connect(self.path, timeout=30, check_same_thread=False)
            c.row_factory = sqlite3.Row
            c.execute('PRAGMA synchronous=NORMAL')
            c.execute('PRAGMA busy_timeout=30000')
            self.local.c = c
        return c

    def close_local(self):
        """Close this thread's connection (each web request runs on its own short-lived thread)."""
        c = getattr(self.local, 'c', None)
        if c is not None:
            self.local.c = None
            try: c.close()
            except Exception: pass

    def meta_get(self, key, default=None):
        r = self.conn().execute('SELECT value FROM meta WHERE key=?', (key,)).fetchone()
        return r[0] if r else default

    def meta_set(self, key, value):
        c = self.conn(); c.execute('INSERT OR REPLACE INTO meta(key,value) VALUES(?,?)', (key, str(value))); c.commit()
