"""GitHub noreply policy for publication, CI and merge verification."""

import re
import subprocess
import sys


NOREPLY = re.compile(rb"[\w+-]+(?:\[bot\])?@users\.noreply\.github\.com")


def is_noreply(email):
    return email == b"noreply@github.com" or NOREPLY.fullmatch(email) is not None


def check_range(revision):
    # Include merges and use raw addresses so a mailmap or replacement
    # object cannot mask a published identity.
    result = subprocess.run([
        "git", "--no-replace-objects", "log", "--no-use-mailmap", "--no-notes",
        "--no-show-signature", "-z", "--format=%H%x00%ae%x00%ce",
        "--end-of-options", revision, "--",
    ], capture_output=True)
    if result.returncode:
        sys.exit("Could not read the commit range for identity checks.")

    fields = result.stdout.split(b"\0")
    if fields.pop() or len(fields) % 3:
        sys.exit("Could not parse commit identities.")
    failed = False
    for i in range(0, len(fields), 3):
        oid, author, committer = fields[i:i + 3]
        for role, email in (("author", author), ("committer", committer)):
            if not is_noreply(email):
                print(f"{oid[:12].decode()} has a non-noreply {role} email (suppressed).", file=sys.stderr)
                failed = True
    if failed:
        sys.exit(1)


if __name__ == "__main__":
    if len(sys.argv) != 2 or not sys.argv[1]:
        sys.exit("Usage: commit_identity.py <revision range>")
    check_range(sys.argv[1])
