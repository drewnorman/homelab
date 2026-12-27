"""Exercise the pinned Jellyfin plugins against synthetic users in the Nix sandbox."""

import json
import os
import re
import secrets
import socket
import sqlite3
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
import zipfile
from contextlib import chdir, closing, contextmanager
from pathlib import Path


LDAP = "http://127.0.0.1:17170"
JELLYFIN = "http://127.0.0.1:8096"
BASE_DN = "dc=fixture,dc=invalid"


def request(path, authorization=None, body=None, *, base=JELLYFIN, expected=200):
    headers = {"Content-Type": "application/json"}
    if authorization:
        headers["Authorization"] = authorization
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(base + path, data=data, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=10) as response:
            status, result = response.status, response.read()
    except urllib.error.HTTPError as error:
        status, result = error.code, None
    assert status == expected, (path, status, expected)
    if result:
        return result if path.startswith("/web/") else json.loads(result)


@contextmanager
def service(command, url):
    with subprocess.Popen(command, stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT) as process:
        try:
            # Jellyfin can serve /health while its API still returns 503 during migrations.
            probe = "/health" if url == LDAP else "/System/Info/Public"
            deadline = time.monotonic() + 90
            while time.monotonic() < deadline:
                assert process.poll() is None, f"{command[0]} exited during startup"
                try:
                    with urllib.request.urlopen(url + probe, timeout=2) as response:
                        if url == LDAP or json.load(response).get("Version"):
                            break
                except (OSError, ValueError):
                    pass
                time.sleep(0.2)
            else:
                raise TimeoutError(f"{command[0]} startup timed out")
            yield
        finally:
            process.terminate()
            try:
                process.wait(timeout=85)
            except subprocess.TimeoutExpired:
                process.kill()
                raise


def provision(passwords):
    groups = ["media", "homelab_admins"]
    desired = {
        "groups": [dict(name=g, requiredForStartup=True, exactMembership=True) for g in groups],
        "users": [
            dict(username=u, email=f"{u}@fixture.invalid", displayName="", hasPassword=True,
                 groups=groups if u != "excluded" else [])
            for u in passwords
        ],
    }
    Path("desired.json").write_text(json.dumps(desired))
    for user, password in passwords.items():
        Path(user).write_text(password)
    subprocess.run(
        [sys.executable, os.environ["provision"], "--apply", "--url", LDAP,
         "--desired", "desired.json", "--admin-password-file", "admin",
         "--set-password", os.environ["passwordHelper"]],
        env={f"LLDAP_PASS_{u.upper()}": str(Path(u).absolute()) for u in passwords},
        check=True, timeout=90,
    )


def set_admin(enabled):
    token = request("/auth/simple/login", base=LDAP, body={
        "username": "admin", "password": Path("admin").read_text(),
    })["token"]

    def graphql(query):
        return request("/api/graphql", f"Bearer {token}", {"query": query}, base=LDAP)["data"]

    groups = graphql("{ groups { id displayName } }")["groups"]
    group = next(g["id"] for g in groups if g["displayName"] == "homelab_admins")
    action = "addUserToGroup" if enabled else "removeUserFromGroup"
    result = graphql(f'mutation {{ {action}(userId:"second", groupId:{group}) {{ ok }} }}')
    assert result[action]["ok"]


def jellyfin():
    subprocess.run(
        [sys.executable, os.environ["renderer"], "--config-file", "plugins/configurations/LDAP-Auth.xml",
         "--bind-password-file", "admin", "--base-dn", BASE_DN,
         "--password-reset-url", "https://fixture.invalid"],
        check=True, timeout=10,
    )
    return service(["jellyfin", "--datadir", str(Path.cwd()), "--configdir", str(Path("config").absolute()),
                    "--cachedir", str(Path("cache").absolute())], JELLYFIN)


def check_session(session, user_id, admin):
    user = request("/Users/Me", session)
    assert user["Id"] == user_id and user["Policy"]["IsAdministrator"] is admin
    request("/Plugins", session, expected=200 if admin else 403)


def check_enhanced_injection():
    # Enhanced injects its own versioned script. A second proxy injection
    # executes the plugin twice and replaces its global state.
    index = request("/web/index.html")
    scripts = re.findall(rb"<script\b[^>]*JellyfinEnhanced/script[^>]*>", index)
    assert len(scripts) == 1, scripts
    assert b"JellyfinEnhanced/script?v=" in scripts[0] and b" defer" in scripts[0]
    listen = "127.0.0.1:18096"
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
        listen {listen};
        location / {{
            proxy_pass {JELLYFIN};
            {os.environ["proxyConfig"]}
        }}
    }}
}}
""")
    proxy = f"http://{listen}"
    with service(["nginx", "-p", str(Path.cwd()), "-c", "nginx.conf", "-e", "stderr"], proxy):
        assert request("/web/index.html", base=proxy) == index


def check_database(ids, second_admin):
    links = ET.parse("plugins/configurations/LDAP-Auth.xml").findall("LdapUsers/LdapUser")
    assert len(links) == len(ids)
    assert {x.findtext("LdapUid"): x.findtext("LinkedJellyfinUserId").replace("-", "").lower()
            for x in links} == ids
    with closing(sqlite3.connect("file:data/jellyfin.db?mode=ro", uri=True)) as db:
        assert db.execute("PRAGMA integrity_check").fetchall() == [("ok",)]
        assert not db.execute("PRAGMA foreign_key_check").fetchall()
        assert db.execute("SELECT count(*) FROM Users").fetchone() == (3,)
        for table, kinds in [("Permissions", 24), ("Preferences", 13)]:
            counts = db.execute(
                f"SELECT count(*), count(DISTINCT Kind), count(UserId) FROM {table} GROUP BY UserId"
            ).fetchall()
            # NULL owners pass SQLite's foreign_key_check, so count them explicitly.
            assert counts == [(kinds, kinds, kinds)] * 3, (table, counts)
        flags = db.execute(
            "SELECT Username, Value FROM Users JOIN Permissions ON Users.Id = UserId WHERE Kind = 0"
        )
        assert dict(flags) == {"recovery": 1, "first": 1, "second": second_admin}


def exercise(passwords):
    ids = {}

    def login(name, expected=200):
        client = f'MediaBrowser Client="Test", Device="Test", DeviceId="{secrets.token_hex(8)}", Version="1"'
        result = request("/Users/AuthenticateByName", client, {"Username": name, "Pw": passwords[name]},
                         expected=expected)
        if result:
            user = result["User"]
            ids.setdefault(name, user["Id"])
            assert user["Name"] == name and user["Id"] == ids[name]
            return f'{client}, Token="{result["AccessToken"]}"'

    with jellyfin():
        request("/Startup/Configuration", body={"UICulture": "en-US", "MetadataCountryCode": "US",
                                                "PreferredMetadataLanguage": "en"}, expected=204)
        request("/Startup/User")
        request("/Startup/User", body={"Name": "recovery", "Password": secrets.token_urlsafe(24)}, expected=204)
        request("/Startup/Complete", body={}, expected=204)
        first, second = login("first"), login("second")
        login("excluded", expected=401)
        check_session(first, ids["first"], True)
        check_session(second, ids["second"], True)
        check_enhanced_injection()
        check_database(ids, True)

    for enabled in (False, True):
        # A restart alone must preserve the stored role. A fresh LDAP login
        # synchronizes the changed group, including for the original session.
        set_admin(enabled)
        with jellyfin():
            check_session(second, ids["second"], not enabled)
            check_session(login("second"), ids["second"], enabled)
            check_session(second, ids["second"], enabled)
            check_session(first, ids["first"], True)
            check_database(ids, enabled)

    with jellyfin():
        check_session(second, ids["second"], True)
        for name in ["first", "second"] * 6:
            session = login(name)
            check_session(session, ids[name], True)
            request("/Sessions/Logout", session, {}, expected=204)
            request("/Users/Me", session, expected=401)
        check_database(ids, True)


def main():
    if {name for _, name in socket.if_nameindex()} != {"lo"}:
        raise RuntimeError("requires isolated networking")
    os.umask(0o077)
    with tempfile.TemporaryDirectory() as tmp, chdir(tmp):
        os.environ.update(HOME=tmp, DOTNET_PROCESSOR_COUNT="4", DOTNET_EnableDiagnostics="0")
        admin = secrets.token_urlsafe(24)
        Path("admin").write_text(admin)
        Path("lldap.toml").write_text(f"""
            http_host = "127.0.0.1"
            http_port = 17170
            ldap_host = "127.0.0.1"
            ldap_port = 3890
            http_url = "{LDAP}"
            ldap_base_dn = "{BASE_DN}"
            database_url = "sqlite://users.db?mode=rwc"
            key_file = "server_key"
            ldap_user_pass = "{admin}"
            jwt_secret = "{secrets.token_urlsafe(32)}"
        """)
        for name, archive in json.loads(os.environ["plugins"]).items():
            with zipfile.ZipFile(archive) as plugin:
                plugin.extractall(Path("plugins") / name)
        with service(["lldap", "run", "--config-file", "lldap.toml"], LDAP):
            passwords = {u: secrets.token_urlsafe(24) for u in ["first", "second", "excluded"]}
            provision(passwords)
            exercise(passwords)


if __name__ == "__main__":
    main()
