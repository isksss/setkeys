"""テスト用の github.com (HTTPS) と syslog (/dev/log)。"""
import http.server
import os
import socket
import ssl
import threading

os.umask(0)
log = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
log.bind("/dev/log")


def syslog():
    while True:
        with open("/tmp/syslog", "ab") as f:
            f.write(log.recv(65536) + b"\n")


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open("/tmp/status") as f:
            status = int(f.read())
        with open("/tmp/keys", "rb") as f:
            body = f.read()
        self.send_response(status if self.path == "/octo.keys" else 404)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


threading.Thread(target=syslog, daemon=True).start()
server = http.server.HTTPServer(("127.0.0.1", 443), Handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain("/tmp/tls.crt", "/tmp/tls.key")
server.socket = context.wrap_socket(server.socket, server_side=True)
server.serve_forever()
