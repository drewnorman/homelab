"""Check the index and working files or every tree in a publication range."""

import argparse
from collections import Counter
from functools import lru_cache
from io import BytesIO
import ipaddress
import json
import os
from pathlib import Path
import re
import subprocess as sp
import sys
import tempfile

from PIL import Image
import yaml

# Isolated Python omits the script directory from the import path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from commit_identity import is_noreply


RULES = {
    "MAC address": rb"(?i)(?<![0-9a-f])(?:[0-9a-f]{2}[:_]){5}[0-9a-f]{2}(?![0-9a-f])",
    "coordinates": rb"""(?i)\b(?:lat|lon|latitude|longitude)\s*[:=]\s*['"]?-?\d+\.\d+""",
    "wireless network": rb"""(?i)\bssid\s*[:=]\s*['"][^'"]+""",
    "private key": rb"-----BEGIN (?:[A-Z ]+ )?PRIVATE KEY-----|AGE-SECRET-KEY-1[A-Z0-9]{20,}",
    "password hash": rb"\$(?:2[aby]\$\d\d\$[./\w]{53}|argon2\w*\$v=|[56y]\$[./\w]+\$[./\w]{20,})",
    "device UUID": rb"(?i)by-uuid/(?!00000000-0000-0000-0000-000000000000)[0-9a-f-]{36}",
    "tailnet host": rb"(?i)\b[\w-]+\.ts\.net\b",
    "personal path": rb"/(?:home|Users)/[a-zA-Z0-9_-]+/",
    "cloud project": rb'(?m)^\s*(?:billing_)?project\s*=\s*"[^"]+"',
    "state bucket": rb'(?m)^\s*bucket\s*=\s*"[^"]+"',
}
PRIVATE = re.compile(
    r"(?i)(?:^|/)(?:(?:notes|\.aws|\.secrets|\.terraform)/.*|\.env(?:\..*)?|id_(?:rsa|ed25519)|"
    r"keys\.txt|tfplan[^/]*|plan\.out|(?:household-network|deployment)\.json|"
    r"household-(?:status|automations)\.yaml|[^/]+\.(?:tfstate(?:\..*)?|tfvars(?:\.json)?|"
    r"tfbackend(?:\.json)?|tfplan|plan|pem|key|p12|pfx|sqlite\d*|log|bak|pcapng?|har|ovpn))$"
)
EMAIL = re.compile(rb"(?i)\b[\w.+-]+@([a-z0-9][a-z0-9.-]*\.[a-z]{2,})\b")
NETWORKS = [ipaddress.ip_network(s) for s in (
    "10." "0.0.0/8", "172." "16.0.0/12", "192." "168.0.0/16", "100." "64.0.0/10",
)]
CIPHER = re.compile(r"ENC\[AES256_GCM,data:[^,\]]+,iv:[^,\]]+,tag:[^,\]]+,type:str\]")
POLICY = "nix/.sops.yaml"


def unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("duplicate field")
    return result


class Loader(yaml.SafeLoader):
    def construct_mapping(self, node, deep=False):
        return unique(self.construct_pairs(node, deep=deep))


@lru_cache(None)
def policy(data):
    return yaml.load(data, Loader=Loader)["creation_rules"]


def encrypted(path, data, rules):
    try:
        doc = (json.loads(data, object_pairs_hook=unique) if path.endswith(".enc")
               else yaml.load(data, Loader=Loader))
        meta = doc.pop("sops")
        if path.endswith(".enc") and set(doc) != {"data"}:
            return False
        if not doc or not all(CIPHER.fullmatch(v) for v in [*doc.values(), meta["mac"]]):
            return False
        rule = next(r for r in policy(rules) if re.search(r["path_regex"], path[4:]))
        group, = rule["key_groups"]
        actual = [key["recipient"] for key in meta["age"]]
        return (actual and sorted(actual) == sorted(group["age"])
                and all("BEGIN AGE ENCRYPTED FILE" in k["enc"] for k in meta["age"])
                and not any(meta.get(k) for k in ("kms", "gcp_kms", "azure_kv", "hc_vault", "pgp", "key_groups")))
    except (ValueError, KeyError, TypeError, AttributeError, StopIteration, yaml.YAMLError, re.error):
        return False


def inspect(path, data, rules):
    if PRIVATE.search(path) and path != ".env.example":
        yield "private file"
    if path.startswith("nix/secrets/") and path not in ("nix/secrets/setup.sh", "nix/secrets/bootstrap.py"):
        if not path.endswith(".yaml.example") and (
                not path.endswith((".yaml", ".enc")) or not encrypted(path, data, rules)):
            yield "plaintext or unexpected SOPS file or recipients"
    if b"\0" in data or path.lower().endswith((".png", ".jpg", ".jpeg", ".webp", ".tiff")):
        try:
            with Image.open(BytesIO(data)) as image:
                if image.getexif() or any(re.search("exif|xmp|gps|location|comment", k, re.I) for k in image.info):
                    yield "image metadata"
                image.load()
        except (OSError, ValueError, SyntaxError, Image.DecompressionBombError):
            yield "unreviewed binary"
        return
    for label, pattern in RULES.items():
        if label == "state bucket" and path == "terraform/gcs.tfbackend.example" and data.strip() == b'bucket = "your-private-state-bucket"':
            continue
        if re.search(pattern, data):
            yield label
    for match in re.finditer(rb"(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])", data):
        try:
            ip = ipaddress.ip_address(match[0].decode())
        except ValueError:
            continue
        if not any(ip in net for net in NETWORKS):
            continue
        line = data[data.rfind(b"\n", 0, match.start()) + 1:].split(b"\n", 1)[0].strip()
        if ((path == "nix/hosts/core/settings.nix" and line == b'frigateContainerIp = "10.88.' b'255.254";')
                or (path == "nix/hosts/core/ingress.nix" and line == b"allow 100.64." b"0.0/10;")):
            continue
        yield "private network address"
        break
    for match in EMAIL.finditer(data):
        address = match[0].lower()
        if (is_noreply(address) or address in (b"git@github.com", b"getty@tty1.service")
                or match[1].lower() in (b"example.org", b"example.com", b"example.net", b"example.invalid")
                or re.fullmatch(rb"\d+\.service", match[1])):
            continue
        yield "email address"
        break


def git(*args):
    return sp.check_output(["git", *args], stderr=sp.DEVNULL)


def entries(records):
    for record in records.rstrip(b"\0").split(b"\0"):
        if record:
            header, path = record.split(b"\t", 1)
            yield header.split(), os.fsdecode(path)


@lru_cache(None)
def blob(oid):
    return git("cat-file", "blob", oid)


def require_history():
    if git("rev-parse", "--is-shallow-repository").strip() != b"false":
        sys.exit("A complete checkout is required to check outgoing history.")


def push_ranges(remote):
    updates = [line.split() for line in sys.stdin]
    outgoing = [(tip, target, old) for _, tip, target, old in updates if tip.strip("0")]
    if not outgoing:
        return  # No-op and deletion-only pushes publish no objects.
    require_history()
    commits = []
    for tip, target, old in outgoing:
        if not old.strip("0"):
            if target == "refs/heads/master":
                sys.exit("No remote master to compare against. Review the full history before publishing.")
            old = f"refs/remotes/{remote}/master"
        try:
            base = git("rev-parse", "--verify", "--end-of-options", old + "^{commit}").strip().decode()
        except sp.CalledProcessError:
            sys.exit("Missing publication base. Fetch the remote and review its master and target refs.")
        # Scan annotated tags too. Never silently peel away an unchecked message.
        while git("cat-file", "-t", tip).strip() == b"tag":
            tag = git("cat-file", "tag", tip)
            yield tip[:10], None, tag, None
            tip = tag.splitlines()[0].split()[1].decode()
        git("cat-file", "-e", tip + "^{commit}")
        revision = base + ".." + tip
        validator = Path(__file__).with_name("check-conventional-commits.sh")
        if sp.run([validator, "--range", revision]).returncode:
            sys.exit("Outgoing commit validation failed.")
        # Resolve each range independently so one ref's base cannot exclude
        # another ref's commits. Inspect shared commits and blobs only once.
        commits.extend(git("rev-list", "--reverse", revision).splitlines())
    yield from trees(dict.fromkeys(commits))


def history(base):
    if git("status", "--porcelain", "--untracked-files=no"):
        sys.exit("Commit or set aside tracked changes before checking publication.")
    require_history()
    revision = "HEAD"
    if base != "full":
        oid = git("rev-parse", "--verify", "--end-of-options", base + "^{commit}").strip()
        git("merge-base", "--is-ancestor", oid, "HEAD")
        revision = oid.decode() + "..HEAD"
    yield from trees(git("rev-list", "--reverse", revision).splitlines())


def trees(commits):
    seen = set()
    for commit in commits:
        where = commit[:10].decode()
        yield where, None, git("cat-file", "commit", commit), None
        tree = {}
        for (_, kind, oid), path in entries(git("ls-tree", "-rz", commit)):
            if kind != b"blob":
                sys.exit("Review nested repositories before publication.")
            tree[path] = oid
        for path, oid in tree.items():
            rule = tree.get(POLICY) if path.startswith("nix/secrets/") else None
            key = path, oid, rule
            if key not in seen:
                seen.add(key)
                yield where, path, blob(oid), blob(rule) if rule else b""


def tracked():
    staged, working = {}, {}
    for (mode, oid, stage), path in entries(git("ls-files", "--stage", "-z")):
        if stage != b"0" or mode == b"160000":
            sys.exit("Resolve conflicts or review nested repositories before scanning.")
        staged[path] = blob(oid)
        file = Path(path)
        if file.parent.resolve() != file.parent.absolute():
            sys.exit("Review a symlinked parent directory before scanning.")
        if file.is_symlink():
            working[path] = os.fsencode(file.readlink())
        elif file.is_file():
            working[path] = file.read_bytes()
    for label, files in (("index", staged), ("working tree", working)):
        for path, data in files.items():
            if label == "working tree" and data == staged[path] and files.get(POLICY) == staged.get(POLICY):
                continue
            yield label + " " + path, path, data, files.get(POLICY, b"")


def check(records):
    findings = Counter()
    first = {}
    contents = set()
    for where, path, data, rules in records:
        if b"\0" not in data:
            contents.add(data)
        if path is None:
            header, _, data = data.partition(b"\n\n")
            emails = re.findall(rb"(?m)^(?:author|committer|tagger) .* <([^>]*)>", header)
            expected = 1 if header.startswith(b"object ") else 2
            if len(emails) != expected or not all(is_noreply(v) for v in emails):
                findings["non-noreply commit identity"] += 1
                first.setdefault("non-noreply commit identity", where)
        for rule in inspect(path or "", data, rules):
            findings[rule] += 1
            first.setdefault(rule, where)

    if contents:
        with tempfile.TemporaryDirectory() as tmp:
            result = sp.run(["gitleaks", "stdin", "--no-banner", "--redact=100", "--ignore-gitleaks-allow"],
                            input=b"\n\n".join(sorted(contents)), cwd=tmp, capture_output=True,
                            env={"PATH": os.environ["PATH"], "HOME": tmp})
        if result.returncode == 1:
            findings["Gitleaks"] += 1
            first["Gitleaks"] = "content scan"
        elif result.returncode:
            sys.exit("Gitleaks failed to scan the candidate.")
    for rule, count in sorted(findings.items()):
        print(f"{rule} ({count}), first in {first[rule]}", file=sys.stderr)
    if findings:
        sys.exit("Privacy review required. Matched lines are suppressed.")
    print(f"Privacy checks passed for {len(contents)} distinct text payloads.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--publish", metavar="BASE", help="check BASE..HEAD or 'full' for all HEAD history")
    mode.add_argument("--pre-push", metavar="REMOTE", help="check the ref updates supplied by Git")
    try:
        args = parser.parse_args()
        if args.pre_push is not None:
            check(push_ranges(args.pre_push))
        elif args.publish is not None:
            check(history(args.publish))
        else:
            check(tracked())
    except (sp.CalledProcessError, OSError):
        sys.exit("Unable to scan all files. Check the Git base, permissions and tools.")
