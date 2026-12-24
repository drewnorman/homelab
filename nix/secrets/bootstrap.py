"""Encrypt in memory and replace individual files only after SOPS succeeds."""

from getpass import getpass
import json
import os
from pathlib import Path
from secrets import token_hex
import subprocess
import sys
import tempfile


def required(key, prompt=None):
    value = os.environ.get(key)
    if not value and prompt:
        value = getpass(prompt + ": ")
    if not value:
        raise SystemExit(f"{key} is required")
    return value


def write_secret(path, values):
    if path.exists():
        # A forced bootstrap may encounter additional fields managed separately.
        old = subprocess.check_output(["sops", "decrypt", "--output-type", "json", path])
        existing = json.loads(old)
        # Bootstrap placeholders and independently managed keys are create-only.
        for key in ("openai-api-key", "grafana-secret-key"):
            if key in existing:
                values.pop(key, None)
        values = {**existing, **values}
    ciphertext = subprocess.run(
        ["sops", "encrypt", "--filename-override", str(path),
         "--input-type", "json", "--output-type", "yaml"],
        input=json.dumps(values).encode(), stdout=subprocess.PIPE, check=True,
    ).stdout
    tmp = tempfile.NamedTemporaryFile(dir=path.parent, suffix=".yaml", delete=False)
    pending = Path(tmp.name)
    try:
        with tmp:
            tmp.write(ciphertext)
        status = subprocess.check_output(["sops", "filestatus", pending])
        if json.loads(status).get("encrypted") is not True:
            raise SystemExit(f"SOPS did not encrypt {path}")
        pending.replace(path)
    finally:
        pending.unlink(missing_ok=True)


def main():
    force = sys.argv[1:] == ["--force"]
    admin = None
    for service in ("edge", "lldap", "authelia", "open-webui"):
        path = Path("secrets") / f"{service}.yaml"
        if path.exists() and not force:
            print(f"Keeping {path}")
            continue
        if service in ("lldap", "authelia") and not admin:
            admin = required("LLDAP_ADMIN_PASSWORD", "LLDAP admin and Authelia bind password")
        if service == "edge":
            values = {
                "cloudflare-dns-api-token": "CLOUDFLARE_DNS_API_TOKEN=" + required("CLOUDFLARE_DNS_API_TOKEN"),
                "grafana-secret-key": token_hex(32),
                "tailscale-auth-key": required("TAILSCALE_AUTH_KEY"),
                "slack-webhook-url": required("SLACK_WEBHOOK_URL"),
            }
        elif service == "lldap":
            values = {"lldap-jwt-secret": token_hex(32), "lldap-admin-password": admin}
            for slot in ("primary", "secondary"):
                values[f"lldap-user-{slot}-password"] = required(
                    f"LLDAP_USER_{slot.upper()}_PASSWORD", f"Password for {slot} account"
                )
        elif service == "authelia":
            values = {
                "authelia-jwt-secret": token_hex(32),
                "authelia-session-secret": token_hex(32),
                "authelia-storage-encryption-key": token_hex(32),
                "authelia-lldap-password": admin,
            }
        else:
            values = {
                "openai-api-key": "replace-with-project-service-account-key",
                "open-webui-secret-key": token_hex(32),
            }
        write_secret(path, values)
        print(f"Encrypted {path}")


if __name__ == "__main__":
    main()
