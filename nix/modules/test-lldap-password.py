"""Exercise the packaged password helper against an isolated, temporary directory."""

import json
import os
import secrets
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path


SERVER, PROVISION, HELPER = sys.argv[1:]


def check_rejections():
    marker = "synthetic-private-value"
    request = dict(base_url="http://127.0.0.1:1", username="fixture", token=marker, password=marker)
    for data, args, diagnostic in (
        (b"", [], b"Invalid password request"),
        (b'{"' + marker.encode() + b'":true}', [], b"Invalid password request"),
        (json.dumps(dict(request, token="")).encode(), [], b"Missing token"),
        (json.dumps(dict(request, password="short")).encode(), [], b"too short"),
        (json.dumps(request).encode(), ["--token", marker], b"Unexpected arguments"),
    ):
        result = subprocess.run(
            [HELPER, *args], input=data, capture_output=True, timeout=10,
            env={"LLDAP_USER_PASSWORD": marker, "LLDAP_TOKEN": marker},
        )
        assert result.returncode != 0 and diagnostic in result.stderr
        assert marker.encode() not in result.stdout + result.stderr
    print("Invalid input and legacy arguments rejected without echoing values.")


def login(url, user, password):
    data = json.dumps({"username": user, "password": password}).encode()
    request = urllib.request.Request(
        url + "/auth/simple/login", data=data, headers={"Content-Type": "application/json"}
    )
    with urllib.request.urlopen(request, timeout=10) as response:
        assert json.load(response).get("token")


def exercise(root, url, admin):
    users = ["first-user", "second"]
    desired = {
        "groups": [{"name": "media", "requiredForStartup": True, "exactMembership": True}],
        "users": [
            dict(username=uid, email=f"{uid}@example.org", displayName="", hasPassword=True,
                 groups=["media"])
            for uid in users
        ],
    }
    (root / "desired.json").write_text(json.dumps(desired))
    (root / "admin").write_text(admin)
    command = [
        sys.executable, PROVISION, "--url", url, "--desired", str(root / "desired.json"),
        "--admin-password-file", str(root / "admin"),
    ]
    env = {"LLDAP_PASS_FIRST_USER": str(root / "first"), "LLDAP_PASS_SECOND": str(root / "second")}
    previous = None
    for iteration in range(2):
        passwords = [secrets.token_urlsafe(16) + ' "☃\\', secrets.token_urlsafe(16)]
        for path, password in zip(env.values(), passwords, strict=True):
            Path(path).write_text(password + "\n")
        for mode in ("--apply", "--verify"):
            # Verification must work without the setter or household password paths.
            apply = mode == "--apply"
            result = subprocess.run(
                [*command, "--set-password", HELPER if apply else "/missing", mode],
                env=env if apply else {}, capture_output=True, timeout=90,
            )
            assert result.returncode == 0, f"{mode} failed"
            assert not result.stderr and result.stdout == b"lldap-provision: directory memberships verified\n"
        for uid, password in zip(users, passwords, strict=True):
            login(url, uid, password)
        if previous:
            for uid, old_password in zip(users, previous, strict=True):
                try:
                    login(url, uid, old_password)
                except urllib.error.HTTPError as error:
                    assert error.code == 401
                else:
                    raise AssertionError("Superseded fixture password still accepted")
            print("Both superseded passwords rejected.")
        previous = passwords
        print(f"Round {iteration + 1}: apply, strict verification and both user logins passed.")


def run(root):
    with socket.socket() as http, socket.socket() as ldap:
        http.bind(("127.0.0.1", 0))
        ldap.bind(("127.0.0.1", 0))
        http_port, ldap_port = http.getsockname()[1], ldap.getsockname()[1]
    url = f"http://127.0.0.1:{http_port}"
    admin = secrets.token_urlsafe(24)
    (root / "lldap.toml").write_text(f"""
        http_host = "127.0.0.1"
        http_port = {http_port}
        ldap_host = "127.0.0.1"
        ldap_port = {ldap_port}
        http_url = "{url}"
        database_url = "sqlite://users.db?mode=rwc"
        key_file = "server_key"
        ldap_user_pass = "{admin}"
        jwt_secret = "{secrets.token_urlsafe(32)}"
    """)
    with subprocess.Popen(
        [SERVER, "run", "--config-file", "lldap.toml"], cwd=root,
        env={"HOME": str(root)}, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    ) as server:
        try:
            for _ in range(150):
                assert server.poll() is None, "Disposable server exited during startup"
                try:
                    with urllib.request.urlopen(url + "/health", timeout=1):
                        break
                except (urllib.error.URLError, TimeoutError):
                    time.sleep(0.2)
            else:
                raise RuntimeError("Disposable server startup timed out")
            login(url, "admin", admin)
            exercise(root, url, admin)
        finally:
            server.terminate()
            try:
                server.wait(timeout=5)
            except subprocess.TimeoutExpired:
                server.kill()


if __name__ == "__main__":
    os.umask(0o077)
    check_rejections()
    with tempfile.TemporaryDirectory() as tmp:
        run(Path(tmp))
