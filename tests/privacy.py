"""Exercise the publication gates and bootstrap with disposable keys and Git data."""

import json
import os
from pathlib import Path
import random
import shutil
import string
import subprocess as sp
import sys
import tempfile

from PIL import Image, PngImagePlugin

root = Path(__file__).resolve().parents[1]
scanner = root / "scripts/check-privacy.py"

with tempfile.TemporaryDirectory() as tmp:
    os.chdir(tmp)
    env = dict(PATH=os.environ["PATH"], HOME=tmp, GIT_CONFIG_NOSYSTEM="1")
    canary = b"synthetic-marker-129"
    private = [
        canary, b"private@" + b"synthetic.invalid", b"192." + b"168.77.21",
        b":".join([b"02", b"00", b"01", b"02", b"03", b"04"]),
        b"latitude = " + b'"12.3"', b"$2b$" + b"12$" + b"a" * 53,
        b"ghp_" + "".join(random.Random(12).choices(string.ascii_letters + string.digits, k=36)).encode(),
    ]

    def run(*args, ok=True, **kw):
        result = sp.run(args, env=env, capture_output=True, **kw)
        if (result.returncode == 0) != ok:
            raise AssertionError(f"Unexpected exit {result.returncode} from {args[0]}")
        return result

    def scan(*args, expected=(), input=None):
        result = run(sys.executable, "-I", scanner, *args, ok=not expected, input=input)
        for label in expected:
            assert label.encode() in result.stderr, result.stderr
        assert all(value not in result.stdout + result.stderr for value in private)

    run("git", "init", "-q")
    run("git", "config", "user.name", "Fixture")
    run("git", "config", "user.email", "123+test@users.noreply.github.com")
    file = Path("config")
    file.write_text("192.0.2.8 alice@example.org\n")
    run("git", "add", "config")
    run("git", "commit", "-qm", "baseline")
    run("git", "tag", "base")
    scan()
    file.write_bytes(b"\n".join(private))
    reasons = ("email address", "private network", "MAC address", "coordinates", "password hash", "Gitleaks")
    scan(expected=reasons)
    run("git", "add", "config")
    file.write_text("clean\n")
    scan(expected=reasons)
    run("git", "-c", "user.email=test@example.org", "commit", "-qm", "feat: temporary")
    run("git", "add", "config")
    run("git", "commit", "-qm", "fix: remove sensitive data")
    scan()
    scan("--publish", "base", expected=(*reasons, "non-noreply commit identity"))
    scan("--publish", "HEAD~1")
    # Feed the pre-push protocol directly. No remote or network is involved.
    def oid(ref):
        return run("git", "rev-parse", ref).stdout.strip()

    zero = b"0" * len(oid("HEAD"))
    def update(tip, old=zero):
        return b"refs/heads/local " + tip + b" refs/heads/topic " + old + b"\n"

    def push(data, *expected):
        scan("--pre-push", "origin", input=data, expected=expected)

    good = update(oid("HEAD"), oid("HEAD~1"))
    file.write_bytes(private[1])
    push(b"")
    push(update(zero, oid("HEAD")))
    push(good)
    scan("--publish", "HEAD~1", expected=("Commit or set aside",))
    run("git", "restore", "config")
    push(update(oid("HEAD")), "Missing publication base")
    push(update(oid("HEAD"), b"1" * len(zero)), "Missing publication base")
    run("git", "update-ref", "refs/remotes/origin/master", "base")
    push(good + update(oid("HEAD")), *reasons)
    push(update(oid("HEAD")) + update(oid("HEAD~1")), "non-noreply commit identity (1)")
    run("git", "update-ref", "refs/remotes/origin/master", "HEAD")
    run("git", "commit", "-q", "--allow-empty", "-m", "invalid subject")
    bad_tip = oid("HEAD")
    run("git", "checkout", "-q", "--detach", "origin/master")
    run("git", "commit", "-q", "--allow-empty", "-m", "docs: clean branch")
    push(update(oid("HEAD")))
    push(update(oid("HEAD")) + update(bad_tip), "Invalid conventional commit")
    run("git", "tag", "-a", "annotated", "-m", private[1])
    push(update(oid("annotated")), "email address")

    meta = PngImagePlugin.PngInfo()
    meta.add_text("exif:GPSLatitude", "synthetic")
    Image.new("RGB", (1, 1)).save("logo.png", pnginfo=meta)
    Path("private.auto.tfvars").write_text("empty")
    run("git", "add", "logo.png", "private.auto.tfvars")
    scan(expected=("image metadata", "private file"))
    run("git", "rm", "-qf", "logo.png", "private.auto.tfvars")

    secrets = Path("nix/secrets")
    secrets.mkdir(parents=True)
    for script in ["setup.sh", "bootstrap.py"]:
        shutil.copy(root / "nix/secrets" / script, secrets)
    key = Path(tmp) / "identity"
    run("age-keygen", "-o", key)
    env["SOPS_AGE_KEY_FILE"] = str(key)
    recipient = run("age-keygen", "-y", key).stdout.decode().strip()
    rules = Path("nix/.sops.yaml")
    rules.write_text("creation_rules:\n  - path_regex: secrets/.*\n    key_groups:\n      - age: [" + recipient + "]\n")
    fields = ["CLOUDFLARE_DNS_API_TOKEN", "TAILSCALE_AUTH_KEY", "SLACK_WEBHOOK_URL",
              "LLDAP_ADMIN_PASSWORD", "LLDAP_USER_PRIMARY_PASSWORD", "LLDAP_USER_SECONDARY_PASSWORD"]
    marker = canary.decode() + '"\\value'
    Path(".env").write_text("".join(f"{k}='{marker}'\n" for k in fields))
    setup = secrets / "setup.sh"
    run("bash", setup, stdin=sp.DEVNULL)
    files = list(secrets.glob("*.yaml"))
    assert len(files) == 4 and not (secrets / "qbittorrent.yaml").exists()
    for path in files:
        assert canary not in path.read_bytes() and path.stat().st_mode & 0o077 == 0
    ldap = secrets / "lldap.yaml"
    values = json.loads(run("sops", "decrypt", "--output-type", "json", ldap).stdout)
    assert values["lldap-user-primary-password"] == values["lldap-admin-password"] == marker
    # Force must retain extra values and the independently provisioned API key.
    web = secrets / "open-webui.yaml"
    run("sops", "set", web, '["openai-api-key"]', json.dumps(marker))
    run("sops", "set", web, '["extra"]', json.dumps(marker))
    run("bash", setup, "--force", stdin=sp.DEVNULL)
    values = json.loads(run("sops", "decrypt", "--output-type", "json", web).stdout)
    assert values["openai-api-key"] == values["extra"] == marker
    run("git", "add", "nix")
    scan()
    edge = secrets / "edge.yaml"
    original = edge.read_bytes()
    rules.write_text(rules.read_text().replace(recipient, "unexpected"))
    scan(expected=("recipients",))
    rules.write_text("creation_rules: []\n")
    run("bash", setup, "--force", ok=False, stdin=sp.DEVNULL)
    assert edge.read_bytes() == original
    edge.unlink()
    run("bash", setup, ok=False, stdin=sp.DEVNULL)
    assert not edge.exists() and not any(canary in f.read_bytes() for f in secrets.iterdir())
    run("git", "restore", "nix")
    edge.write_bytes(original + b"plaintext: unsafe\n")
    scan(expected=("plaintext",))
    run("git", "restore", "nix")
    binary = secrets / "example.enc"
    binary.write_bytes(run("sops", "encrypt", "--filename-override", "secrets/example.enc",
                           "--input-type", "binary", "--output-type", "binary",
                           cwd="nix", input=canary).stdout)
    run("git", "add", "nix")
    scan()
    binary.write_text('{"data":"plain","sops":{}}')
    scan(expected=("plaintext",))
print("Privacy and secret bootstrap tests passed.")
