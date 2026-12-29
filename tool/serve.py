"""Serves the built game and its road data to this computer. usage: serve.py [port] [build dir] [route dir]
HOST=<this Mac's Wi-Fi address> lets a phone on the same Wi-Fi play too (see phone.sh)."""
import http.server, os, sys, time
from pathlib import Path
here = Path(__file__).resolve().parent.parent
port = int(sys.argv[1]) if len(sys.argv) > 1 else 8111
game = Path(sys.argv[2]) if len(sys.argv) > 2 else here/'build'/'game'
host = os.environ.get('HOST', '127.0.0.1')
route = Path(sys.argv[3]) if len(sys.argv) > 3 else here/'route_data'
# A phone has no console to look at. When one plays over Wi-Fi, its page tells this computer (and nobody else) what went wrong.
away = host not in ('127.0.0.1', 'localhost')
WATCH = b'''<script>(() => {
  const t0 = performance.now(), q = []; let sent = 0;
  const say = (k, v) => { if (sent++ < 400) q.push(((performance.now() - t0) / 1000).toFixed(1) + 's ' + k + ' ' + String(v).slice(0, 700)); };
  const send = () => { if (q.length) fetch('/trouble', { method: 'POST', body: q.splice(0).join('\\n'), keepalive: true }).catch(() => {}); };
  for (const k of ['log', 'warn', 'error']) { const f = console[k]; console[k] = (...a) => { say(k, a.join(' ')); f.apply(console, a); }; }
  addEventListener('error', e => say('ERROR', e.message + ' ' + (e.filename ?? '') + ':' + (e.lineno ?? '')), true);
  addEventListener('unhandledrejection', e => say('REJECTED', e.reason));
  for (const k of ['webglcontextlost', 'pagehide', 'visibilitychange']) addEventListener(k, () => { say(k, document.visibilityState); send(); }, true);
  const g = document.createElement('canvas').getContext('webgl2');
  say('device', navigator.userAgent + ' | ' + screen.width + 'x' + screen.height + '@' + devicePixelRatio + ' | webgl2 ' + !!g + (g ? ' texture ' + g.getParameter(g.MAX_TEXTURE_SIZE) + ' ' + g.getSupportedExtensions().join(' ') : ''));
  g?.getExtension('WEBGL_lose_context')?.loseContext();
  let last = '', frames = 0, from = performance.now(); const beat = () => { frames++; requestAnimationFrame(beat); }; requestAnimationFrame(beat); setInterval(() => { const r = performance.getEntriesByType('resource'), s = globalThis.gameState ? JSON.parse(globalThis.gameState) : {}; const now = (s.phase ?? 'loading') + '/' + (s.screen ?? '') + ' s ' + (s.s ?? '') + ' | ' + r.length + ' files, ' + (r.reduce((a, x) => a + (x.encodedBodySize || 0), 0) / 1e6).toFixed(1) + ' MB, slowest ' + Math.max(0, ...r.map(x => x.duration)).toFixed(0) + ' ms | ' + (frames * 1000 / (performance.now() - from)).toFixed(0) + ' frames/s | ' + String(globalThis.spikeInfo ?? '').slice(0, 420); frames = 0; from = performance.now(); if (now !== last) say('state', last = now); send(); }, 2000);
  try { performance.setResourceTimingBufferSize(3000); } catch (_) {}
})();</script>'''
class Handler(http.server.SimpleHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map, '.wasm': 'application/wasm', '.mjs': 'text/javascript', '.js': 'text/javascript'}
    def translate_path(self, path):
        clean = path.split('?', 1)[0].split('#', 1)[0]
        root, rest = (route, clean[6:]) if clean.startswith('/route/') else (game, clean)
        self.directory = str(root); return super().translate_path(rest or '/')
    def end_headers(self):
        self.send_header('Cross-Origin-Opener-Policy', 'same-origin'); self.send_header('Cross-Origin-Embedder-Policy', 'credentialless')
        self.send_header('Cache-Control', 'no-cache'); super().end_headers()
    def log_message(self, *a): pass
    def do_GET(self):
        if away and self.path.split('?')[0] in ('/', '/index.html'):
            page = (game/'index.html').read_bytes().replace(b'<head>', b'<head>' + WATCH, 1)
            self.send_response(200); self.send_header('Content-Type', 'text/html; charset=utf-8'); self.send_header('Content-Length', str(len(page))); self.end_headers(); self.wfile.write(page); return
        start = time.time()
        try: super().do_GET()
        except (ConnectionError, TimeoutError): print(f'{time.strftime("%X")} cut off after {time.time() - start:.1f} s: {self.path}', flush=True); self.close_connection = True
        else:
            if away and time.time() - start > 2: print(f'{time.strftime("%X")} slow, {time.time() - start:.1f} s: {self.path}', flush=True)
    def do_POST(self):
        text = self.rfile.read(min(int(self.headers.get('Content-Length', 0)), 300000)).decode('utf-8', 'replace')
        if away and self.path == '/trouble':
            for line in text.splitlines(): print(f'{time.strftime("%X")} {self.client_address[0]} {line}', flush=True)
        self.send_response(204); self.send_header('Content-Length', '0'); self.end_headers()
if not (game/'index.html').exists(): sys.exit(f'No build in {game}. Run ./play.sh, which builds it first.')
if not (route/'road.bin').exists(): sys.exit(f'No road data in {route}. See README.md for how to build it.')
class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True
    def handle_error(self, request, address):
        # Phones drop idle connections all the time.
        if not isinstance(sys.exc_info()[1], (ConnectionError, TimeoutError)): super().handle_error(request, address)
with Server((host, port), Handler) as s:
    print(f'Highway 1 is ready: http://{host}:{port}/', flush=True); s.serve_forever()
