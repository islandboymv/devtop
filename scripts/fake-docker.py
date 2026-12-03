"""Stand-in Docker engine for end-to-end tests: python3 fake-docker.py <socket path>"""
import json, os, socketserver, sys, http.server
C = [{"Id": f"id{i}", "Names": [f"/{n}"], "Image": img, "State": st, "Status": s, "Labels": lab, "Ports": [{"PrivatePort": 80 if n == "shop-web" else p, "PublicPort": p}] if p else []}
     for i, (n, img, st, s, lab, p) in enumerate([
        ("shop-web", "nginx:1.27", "running", "Up 2 hours", {"com.docker.compose.project": "shop", "com.docker.compose.project.working_dir": "/tmp",
                                                                  "caddy": "http://shop.e2e.local", "caddy.reverse_proxy": "{{upstreams 80}}"}, 8080),
        ("shop-db", "postgres:17", "running", "Up 2 hours", {"com.docker.compose.project": "shop"}, 5433),
        ("old-cache", "redis:8", "exited", "Exited (0) 3 days ago", {}, 0)])]
N = [0]
class H(http.server.BaseHTTPRequestHandler):
    def out(self, code, body=b""):
        self.send_response(code); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass
    def address_string(self): return "x"
    def do_GET(self):
        if "/containers/json" in self.path: return self.out(200, json.dumps(C).encode())
        if "/stats" in self.path:
            N[0] += 1
            return self.out(200, json.dumps({"cpu_stats": {"cpu_usage": {"total_usage": N[0] * 50}, "system_cpu_usage": N[0] * 1000, "online_cpus": 8}, "memory_stats": {"usage": 90 << 20, "stats": {}}}).encode())
        if "/logs" in self.path:
            m = b"hello from the container\n"; return self.out(200, bytes([1, 0, 0, 0]) + len(m).to_bytes(4, "big") + m)
        self.out(404, b'{"message":"not found"}')
    def do_POST(self):
        _, _, i, act = self.path.split("/")[:4]
        for c in C:
            if c["Id"] == i:
                if c["Names"] == ["/shop-db"] and act == "stop": return self.out(409, b'{"message":"database is busy"}')
                c["State"] = "exited" if act == "stop" else "running"; c["Status"] = "Exited (0) now" if act == "stop" else "Up 1 second"
                return self.out(204)
        self.out(404, b'{"message":"no such container"}')
class S(socketserver.ThreadingMixIn, socketserver.UnixStreamServer): daemon_threads = True
if os.path.exists(sys.argv[1]): os.unlink(sys.argv[1])
S(sys.argv[1], H).serve_forever()
