#!/usr/bin/env python3
"""哈基瑞网页版本地服务：静态页面 + 反向代理（绕开浏览器跨域）
   iPhone 用 Safari 打开 http://<本机IP>:8080 即可用，无需签名、无需 IPA。"""
import http.server, socketserver, urllib.request, urllib.parse, ssl, os, sys, json

ROOT = os.path.dirname(os.path.abspath(__file__))
CTX = ssl.create_default_context()
CTX.check_hostname = False
CTX.verify_mode = ssl.CERT_NONE          # 车厂网关链路自己握手，这里不复核证书

ALLOW_HOSTS = {
    "uaa2c.chery.cn",
    "mobile-consumer-sapp.chery.cn",
    "app-lioncloud.mychery.com",
    "cloudrivechery.mychery.com",
}

class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **kw):
        super().__init__(*a, directory=ROOT, **kw)

    def log_message(self, fmt, *args):
        sys.stderr.write("%s - %s\n" % (self.address_string(), fmt % args))

    def _cors(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "*")
        self.send_header("Access-Control-Allow-Methods", "GET,POST,OPTIONS")

    def do_OPTIONS(self):
        self.send_response(204)
        self._cors()
        self.end_headers()

    def do_GET(self):
        if self.path.startswith("/proxy"):
            return self._proxy()
        return super().do_GET()

    def do_POST(self):
        if self.path.startswith("/proxy"):
            return self._proxy()
        self.send_error(405)

    def _proxy(self):
        q = urllib.parse.urlparse(self.path)
        params = urllib.parse.parse_qs(q.query)
        target = (params.get("u") or [""])[0]
        host = urllib.parse.urlparse(target).hostname or ""
        if host not in ALLOW_HOSTS:
            self.send_error(403, "host not allowed")
            return

        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length else None

        req = urllib.request.Request(target, data=body, method=self.command)
        for k, v in self.headers.items():
            if k.lower() in ("host", "content-length", "connection", "origin", "referer"):
                continue
            req.add_header(k, v)

        try:
            with urllib.request.urlopen(req, timeout=25, context=CTX) as resp:
                data = resp.read()
                status = resp.status
                ctype = resp.headers.get("Content-Type", "application/json")
        except urllib.error.HTTPError as e:
            data = e.read()
            status = e.code
            ctype = e.headers.get("Content-Type", "application/json")
        except Exception as e:
            payload = json.dumps({"error": "proxy", "message": str(e)}).encode()
            self.send_response(502)
            self._cors()
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
            return

        self.send_response(status)
        self._cors()
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8080
    print(f"哈基瑞网页版: http://0.0.0.0:{port}/")
    Server(("0.0.0.0", port), Handler).serve_forever()
