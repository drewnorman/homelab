"""Run the guest's nginx directives against isolated Unix-socket backends."""

import http.client
import os
import socket
import socketserver
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler
from pathlib import Path


class Backend(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path == "/auth":
            self.send_response(self.server.auth_status)
            self.send_header("Remote-User", "fixture")
            self.send_header("Remote-Email", "fixture@example.org")
            self.send_header("Remote-Name", "Example User")
            if self.server.groups:
                self.send_header("Remote-Groups", self.server.groups)
        else:
            self.server.forwarded.append(self.headers)
            self.send_response(204)
        self.end_headers()


def check(backend, groups, role, status=200):
    backend.auth_status = status
    backend.groups = groups
    backend.forwarded = []
    # Try to override every identity field at the client boundary.
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(5)
        client.connect("frontend.sock")
        client.sendall(
            b"GET / HTTP/1.1\r\nHost: ai.example.org\r\nConnection: close\r\n"
            b"Remote-User: forged\r\nRemote-Name: Forged\r\nRemote-Email: forged@example.org\r\n"
            b"Remote-Groups: ai_users,ai_admins\r\nX-Forwarded-User: forged\r\n"
            b"X-OpenWebUI-Role: admin\r\n\r\n"
        )
        with http.client.HTTPResponse(client) as response:
            response.begin()
            assert response.status == (204 if role else status), (groups, response.status)
    if not role:
        assert not backend.forwarded, "denied request reached the application"
        return
    (headers,) = backend.forwarded
    for name, value in {
        "Remote-User": "fixture",
        "Remote-Name": "Example User",
        "Remote-Email": "fixture@example.org",
        "Remote-Groups": groups,
        "X-Forwarded-User": "fixture",
        "X-OpenWebUI-Role": role,
    }.items():
        assert headers.get_all(name, []) == ([value] if value else []), (groups, name)


def main():
    root = Path.cwd()
    Path("nginx.conf").write_text(f"""
daemon off;
master_process off;
pid nginx.pid;
error_log stderr;
events {{}}
http {{
    access_log off;
    client_body_temp_path client;
    proxy_temp_path proxy;
    fastcgi_temp_path fastcgi;
    scgi_temp_path scgi;
    uwsgi_temp_path uwsgi;
    server {{
        listen unix:{root}/frontend.sock;
        location /authelia {{
            proxy_pass http://unix:{root}/backend.sock:/auth;
            {os.environ["authConfig"]}
        }}
        location / {{
            proxy_pass http://unix:{root}/backend.sock:;
            {os.environ["proxyConfig"]}
        }}
    }}
    {os.environ["httpConfig"]}
}}
""")
    with socketserver.UnixStreamServer("backend.sock", Backend) as backend:
        threading.Thread(target=backend.serve_forever, daemon=True).start()
        with subprocess.Popen(
            ["nginx", "-p", f"{root}/", "-c", "nginx.conf", "-e", "stderr"]
        ) as nginx:
            try:
                for _ in range(200):
                    if nginx.poll() is not None:
                        raise RuntimeError("nginx exited before serving requests")
                    if Path("frontend.sock").is_socket():
                        break
                    time.sleep(0.01)
                # The auth responder controls admission. nginx assigns the role after admission.
                check(backend, "ai_users", "user")
                check(backend, "ai_users,ai_admins", "admin")
                check(backend, "ai_admins,ai_users", "admin")
                check(backend, "media, ai_admins , ai_users", "admin")
                check(backend, "ai_users,ai_admins_extra", "user")
                check(backend, "other_ai_admins,ai_users", "user")
                check(backend, "ai_users,AI_ADMINS", "user")
                check(backend, "", "user")
                check(backend, "", None, 401)
                check(backend, "ai_admins", None, 403)
            finally:
                nginx.terminate()
                backend.shutdown()


if __name__ == "__main__":
    main()
