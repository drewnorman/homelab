#!/usr/bin/env bash
set -euo pipefail

source tests/fixture.sh
mkdir "$tmp"/{scripts,bin}
cp justfile "$tmp"
cp scripts/{merge,commit_identity}.py "$tmp/scripts"
cd "$tmp"
git init -q
git remote add origin git@github.com:drewnorman/homelab.git
export PATH="$tmp/bin:$PATH"
unset GH_TOKEN GITHUB_TOKEN
private=fixture@example.org
email=123+fixture@users.noreply.github.com
git -c user.name=Fixture -c user.email="$email" commit -q --allow-empty -m 'test: reviewed tip'
FIXTURE_HEAD=$(git rev-parse HEAD)
export FIXTURE_HEAD

# Only a fake gh is used. Record every attempt before checking the exact flags.
cat > bin/gh <<'STUB'
#!/usr/bin/env python3
import json
import os
import sys

case = os.environ.get("SCENARIO", "success")
args = sys.argv[1:]
repo = "drewnorman/homelab"
target = "github.com/" + repo
base, head, sha = "a" * 40, os.environ["FIXTURE_HEAD"], "c" * 40
email = "fixture@users.noreply.github.com" if case == "legacy" else "123+fixture@users.noreply.github.com"
if args[:2] == ["pr", "view"]:
    assert args[2:6] == ["12", "--repo", target, "--json"]
    checks = [dict(workflowName="ci", name=name, status="COMPLETED", conclusion="SUCCESS")
              for name in ("commits", "nix", "opentofu")]
    if case == "missing":
        checks.pop()
    if case in ("FAILURE", "SKIPPED"):
        checks[0]["conclusion"] = case
    if case == "running":
        checks[0].update(status="IN_PROGRESS", conclusion=None)
    pr = dict(state="CLOSED" if case == "closed" else "OPEN", isDraft=case == "draft",
              baseRefName="other" if case == "wrong-base" else "master",
              mergeStateStatus="BEHIND" if case == "stale" else "CLEAN",
              headRefOid="b" * 40 if case == "new-head" else head,
              baseRefOid=base, statusCheckRollup=checks)
    assert set(args[6].split(",")) == pr.keys()
    print(json.dumps(pr))
elif args[:2] == ["pr", "merge"]:
    with open("attempts", "a") as log:
        log.write("merge\n")
    assert args == ["pr", "merge", "12", "--repo", target, "--merge",
                    "--author-email", email, "--match-head-commit", head]
    if case == "changed-head":
        sys.exit("rejected fixture@example.org")
else:
    assert args[:3] == ["api", "--hostname", "github.com"]
    path = args[3]
    if path == "user":
        assert args[4:] == ["--jq", "{login,id}"]
        print(json.dumps(dict(login="fixture", id=123)))
    elif path == f"repos/{repo}/pulls/12":
        print(json.dumps(dict(merged=True, merge_commit_sha=sha, base=dict(ref="master"), head=dict(sha=head))))
    elif path == f"repos/{repo}/commits/{sha}":
        parents = [dict(sha=base), dict(sha=head)]
        if case == "squash":
            parents.pop()
        if case == "changed-base":
            parents[0]["sha"] = "d" * 40
        author = "fixture@example.org" if case == "author" else email
        committer = "fixture@example.org" if case == "committer" else "noreply@github.com"
        print(json.dumps(dict(parents=parents, commit=dict(author=dict(email=author), committer=dict(email=committer)))))
    else:
        sys.exit("Unexpected API request")
STUB
chmod +x bin/gh
[[ $(command -v gh) == "$tmp/bin/gh" ]]

# test-operations already supplied pinned Python before isolating HOME.
merge_pr() { just --set python_env '' merge "$1"; }

reject() {
  : > attempts
  if SCENARIO=$1 merge_pr "${4:-12}" >report 2>&1; then
    echo "Unexpected merge success for $1" >&2
    exit 1
  fi
  if ! grep -Fq "$3" report || [[ $(wc -l < attempts) -ne $2 ]]; then
    echo "Wrong failure or merge attempt count for $1" >&2
    exit 1
  fi
  if grep -Fq "$private" report; then exit 1; fi
}
reject missing-email 0 'Set Git user.email'
git config user.email "$private"
reject private-email 0 'Set Git user.email'
git config user.email other@users.noreply.github.com
reject wrong-account 0 'does not match the signed-in GitHub account'
git config user.email '123+fixture[bot]@users.noreply.github.com'
reject bot-account 0 'does not match the signed-in GitHub account'
git config user.email "$email"
reject invalid-number 0 'Usage: just merge' '12; exit 0'
git remote set-url origin https://github.com/example/other.git
reject wrong-origin 0 'Expected origin'
git remote set-url origin https://github.com/drewnorman/homelab.git
for case in closed draft wrong-base; do
  reject "$case" 0 'Expected an open, ready-for-review PR'
done
reject stale 0 'PR is not ready to merge'
for case in missing FAILURE SKIPPED running; do
  reject "$case" 0 'All three CI jobs'
done
reject new-head 0 'PR head differs from local HEAD'
reject changed-head 1 'Merge command failed'
for case in author committer; do
  reject "$case" 1 'Published merge identity mismatch'
done
for case in squash changed-base; do
  reject "$case" 1 'Unexpected merge parents'
done
for case in success legacy; do
  if [[ $case == legacy ]]; then git config user.email fixture@users.noreply.github.com; fi
  : > attempts
  SCENARIO=$case merge_pr 12 >report 2>&1
  test "$(wc -l < attempts)" -eq 1
  grep -q 'Verified both parents' report
  grep -Eq 'https://github.com/drewnorman/homelab/commit/c{40}/checks$' report
done
echo 'Guarded merge tests passed.'
