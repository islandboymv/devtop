# A stand-in for Ollama's local API, for the end-to-end run: one loaded model until it is unloaded.
#   python3 scripts/fake-ollama.py <port>
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer

models = [{"name": "e2e-model:1b", "model": "e2e-model:1b", "size": 1300000000, "size_vram": 1300000000,
           "details": {"parameter_size": "1.2B", "quantization_level": "Q4_K_M"}, "expires_at": "2318-01-01T00:00:00.000000+00:00"}]

class H(BaseHTTPRequestHandler):
    def reply(self, code, body):
        d = json.dumps(body).encode()
        self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(d))); self.end_headers(); self.wfile.write(d)
    def do_GET(self):
        self.reply(200, {"models": models}) if self.path == "/api/ps" else self.reply(404, {"error": "not found"})
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        if self.path == "/api/generate" and body.get("keep_alive") == 0:
            models[:] = [m for m in models if m["name"] != body.get("model")]
            return self.reply(200, {"model": body.get("model"), "done": True, "done_reason": "unload"})
        self.reply(400, {"error": "unexpected request"})
    def log_message(self, *a): pass

HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
