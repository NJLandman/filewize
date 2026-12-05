"""Local-only HTTP API for the FileWize window. Listens on 127.0.0.1 only, on a random port, and every
request must carry the secret token from engine.json (so web pages and other users cannot read the index)."""
import json, os, secrets, sys, threading, time, urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from . import VERSION, search, dupes, merge, cleanup


class _Server(ThreadingHTTPServer):
    def handle_error(self, request, client_address):
        import sys
        ex = sys.exc_info()[1]
        if isinstance(ex, (ConnectionResetError, ConnectionAbortedError, BrokenPipeError, TimeoutError)):
            return   # the window closed a connection early: normal, not an error
        super().handle_error(request, client_address)


def make_handler(engine, token, server_ref):
    class H(BaseHTTPRequestHandler):
        protocol_version = 'HTTP/1.1'

        def log_message(self, *a):
            pass

        def _send(self, code, obj):
            data = json.dumps(obj, ensure_ascii=False).encode('utf-8')
            self.send_response(code)
            self.send_header('Content-Type', 'application/json; charset=utf-8')
            self.send_header('Content-Length', str(len(data)))
            self.end_headers(); self.wfile.write(data)

        def _auth(self):
            if self.headers.get('X-FileWize-Token') != token:
                self._send(403, {'error': 'no'}); return False
            host = (self.headers.get('Host') or '').split(':')[0]
            if host not in ('127.0.0.1', 'localhost'):
                self._send(403, {'error': 'no'}); return False
            return True

        def _body(self):
            n = int(self.headers.get('Content-Length') or 0)
            if not n:
                return {}
            return json.loads(self.rfile.read(n).decode('utf-8-sig'))

        def finish(self):
            try:
                super().finish()
            finally:
                engine.db.close_local()

        def do_GET(self):
            if not self._auth(): return
            u = urllib.parse.urlparse(self.path); qs = dict(urllib.parse.parse_qsl(u.query))
            try:
                if u.path == '/ping':
                    return self._send(200, {'ok': True, 'version': VERSION, 'pid': os.getpid()})
                if u.path == '/status':
                    return self._send(200, engine.status())
                if u.path == '/duplicates':
                    return self._send(200, engine.dupes.get(start=qs.get('start', '1') == '1'))
                if u.path == '/cleanup/same-name':
                    return self._send(200, cleanup.same_name(engine))
                if u.path == '/cleanup/large-files':
                    return self._send(200, cleanup.large_files(engine, qs.get('min_size', cleanup.LARGE_MIN), qs.get('limit', cleanup.LARGE_LIMIT)))
                if u.path == '/cleanup/empty-folders':
                    return self._send(200, cleanup.empty_folders(engine))
                self._send(404, {'error': 'unknown'})
            except Exception as ex:
                engine.log('GET %s: %r' % (u.path, ex)); self._send(500, {'error': str(ex)})

        def do_POST(self):
            if not self._auth(): return
            u = urllib.parse.urlparse(self.path)
            try:
                b = self._body()
                if u.path == '/search':
                    return self._send(200, search.search(engine, b.get('q', ''), b.get('filters') or {}, int(b.get('limit', 150))))
                if u.path == '/preview':
                    return self._send(200, search.preview(engine, b['path']))
                if u.path == '/keep-both':
                    dupes.keep_both(engine, b['key']); return self._send(200, {'ok': True})
                if u.path == '/merge-preview':
                    return self._send(200, merge.preview(b['a'], b['b'], b.get('target')))
                if u.path == '/merge-apply':
                    r = merge.apply(b['a'], b['b'], b['target'], b['token'], os.path.join(engine.data_dir, 'merge-backups'))
                    if r.get('ok'):
                        engine.refresh_path(r['target'])
                    return self._send(200, r)
                if u.path == '/same-content':   # re-checked right before "keep one, delete the others"
                    return self._send(200, dupes.same_content(b['paths']))
                if u.path == '/adopt':          # a new FileWize window took over this engine
                    server_ref[0].adopt_list.append(int(b['pid'])); return self._send(200, {'ok': True})
                if u.path == '/forget':      # the window deleted (Recycle Bin) or moved a file
                    return self._send(200, {'ok': engine.forget_path(b['path'])})
                if u.path == '/reload':      # engine-config.json changed (folders, pause)
                    engine.reload(); return self._send(200, {'ok': True})
                if u.path == '/rescan':
                    engine.need_scan = True; engine.wake.set(); return self._send(200, {'ok': True})
                if u.path == '/shutdown':
                    self._send(200, {'ok': True})
                    threading.Thread(target=server_ref[0].shutdown, daemon=True).start(); return
                self._send(404, {'error': 'unknown'})
            except Exception as ex:
                engine.log('POST %s: %r' % (u.path, ex)); self._send(500, {'error': str(ex)})
    return H


def serve(engine, port=0):
    token = secrets.token_hex(24)
    ref = [None]
    srv = _Server(('127.0.0.1', port), make_handler(engine, token, ref))
    srv.daemon_threads = True
    ref[0] = srv
    srv.adopt_list = []
    info = {'port': srv.server_address[1], 'token': token, 'pid': os.getpid(), 'version': VERSION, 'started': time.strftime('%Y-%m-%dT%H:%M:%S')}
    p = os.path.join(engine.data_dir, 'engine.json')
    with open(p + '.tmp', 'w', encoding='utf-8') as f:
        json.dump(info, f)
    os.replace(p + '.tmp', p)
    return srv, info
