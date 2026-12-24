"""Merge a ready homelab PR using the authenticated user's noreply address."""

import json
import os
from pathlib import Path
import re
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from commit_identity import is_noreply


REPO = "drewnorman/homelab"
TARGET = f"github.com/{REPO}"
REQUIRED = {"commits", "nix", "opentofu"}


def run(*args):
    # Errors from Git or gh may quote the address or other private metadata.
    result = subprocess.run(args, capture_output=True, stdin=subprocess.DEVNULL)
    if result.returncode:
        if args[:3] == ("gh", "pr", "merge"):
            sys.exit("Merge command failed. Check the PR and its current head before retrying.")
        sys.exit(f"{' '.join(args[:2])} failed. Check Git configuration, authentication and PR status.")
    return result.stdout.removesuffix(b"\n")


def api(path, *args):
    return json.loads(run("gh", "api", "--hostname", "github.com", path, *args))


def merge_email():
    origin = run("git", "remote", "get-url", "origin").decode().removesuffix(".git")
    if origin.lower() not in (f"git@github.com:{REPO}", f"https://{TARGET}", f"ssh://git@{TARGET}"):
        sys.exit(f"Expected origin to point to {TARGET}.")
    email = run("git", "config", "--get", "--default", "", "user.email")
    if not is_noreply(email) or email == b"noreply@github.com":
        sys.exit("Set Git user.email to your GitHub noreply address before merging.")
    user = api("user", "--jq", "{login,id}")
    login = user["login"].lower()
    if email.decode().lower() not in (f"{login}@users.noreply.github.com",
                                     f"{user['id']}+{login}@users.noreply.github.com"):
        sys.exit("Git user.email does not match the signed-in GitHub account.")
    return email.decode()


def ready_pr(number):
    fields = "state,isDraft,baseRefName,baseRefOid,headRefOid,mergeStateStatus,statusCheckRollup"
    pr = json.loads(run("gh", "pr", "view", number, "--repo", TARGET, "--json", fields))
    if pr["state"] != "OPEN" or pr["isDraft"] is not False or pr["baseRefName"] != "master":
        sys.exit("Expected an open, ready-for-review PR targeting master.")
    if pr["mergeStateStatus"] != "CLEAN":
        sys.exit("PR is not ready to merge. Check branch protection, conflicts and CI.")
    checks = [c for c in pr["statusCheckRollup"]
              if c.get("workflowName") == "ci" and c.get("name") in REQUIRED]
    if {c["name"] for c in checks} != REQUIRED or any(
        c["status"] != "COMPLETED" or c["conclusion"] != "SUCCESS" for c in checks
    ):
        sys.exit("All three CI jobs (commits, nix, opentofu) must have succeeded.")
    base, head = pr["baseRefOid"], pr["headRefOid"]
    if not all(re.fullmatch("[0-9a-f]{40}", oid) for oid in (base, head)):
        sys.exit("Missing or invalid PR commit IDs.")
    return base, head


def verify_merge(number, base, head, email):
    pr = api(f"repos/{REPO}/pulls/{number}")
    if not pr["merged"] or pr["base"]["ref"] != "master" or pr["head"]["sha"] != head:
        sys.exit("Could not confirm the requested merge on master.")
    sha = pr["merge_commit_sha"]
    print(f"Merged PR #{number} at https://{TARGET}/commit/{sha}", flush=True)
    commit = api(f"repos/{REPO}/commits/{sha}")
    if [p["sha"] for p in commit["parents"]] != [base, head]:
        sys.exit("Unexpected merge parents. Inspect the published commit.")
    author = commit["commit"]["author"]["email"]
    committer = commit["commit"]["committer"]["email"]
    if author != email or not is_noreply(committer.encode()):
        sys.exit("Published merge identity mismatch. Inspect the commit. Addresses suppressed.")
    print("Verified both parents, author and committer.")
    print(f"Follow post-merge CI at https://{TARGET}/commit/{sha}/checks")


def main():
    if len(sys.argv) != 2 or not re.fullmatch(r"[1-9][0-9]*", sys.argv[1]):
        sys.exit("Usage: just merge <PR number>")
    os.environ["GH_PROMPT_DISABLED"] = "1"
    number = sys.argv[1]
    reviewed = run("git", "rev-parse", "--verify", "HEAD").decode()
    email = merge_email()
    base, head = ready_pr(number)
    if head != reviewed:
        sys.exit("PR head differs from local HEAD. Check out and review the PR tip before merging.")
    print(f"Merging {REPO}#{number} at {head} into master.", flush=True)
    run("gh", "pr", "merge", number, "--repo", TARGET, "--merge",
        "--author-email", email, "--match-head-commit", head)
    print("Merge submitted. Checking the published commit.", flush=True)
    verify_merge(number, base, head, email)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        sys.exit("Cannot verify Git or GitHub data. Check the PR before retrying.")
