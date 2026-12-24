#!/usr/bin/env bash
set -euo pipefail

source tests/fixture.sh
root=$PWD
cd "$tmp"
git init -q -b master
git config user.name Fixture
git config user.email test@users.noreply.github.com
mkdir scripts
cp "$root/scripts/check-conventional-commits.sh" scripts/
git config core.hooksPath "$root/.githooks"

reject() {
  if "$@" 2>/dev/null; then
    echo "Unexpected success: $*" >&2
    exit 1
  fi
}

commit() { git commit --allow-empty -qm "$1"; }
check() { scripts/check-conventional-commits.sh --range "$1"; }

commit 'chore: initialize'
git switch -qc topic
echo example > service
git add service
commit 'feat(lab/core)!: adjust services'
git switch -q master
git merge -q --no-ff topic
git revert --no-edit topic >/dev/null
git revert --no-edit HEAD >/dev/null
for rev in HEAD HEAD^; do
  git show -s --format=%B "$rev" | scripts/check-conventional-commits.sh --message-file /dev/stdin
done
check HEAD
check HEAD..HEAD
reject check missing-base..HEAD
for bad in 'missing type' 'fix:   ' 'Merge pretend' $'fix:\nmissing summary' $'# note\nfeat: misleading'; do
  reject commit "$bad"
  git commit -q --allow-empty --no-verify -m "$bad"
  reject check HEAD^!
done
commit 'docs: update guide'
reject check HEAD~2..HEAD

identities() { python3 -I "$root/scripts/commit_identity.py" "$1"; }
identities HEAD
identities HEAD..HEAD
reject identities missing-base..HEAD

GIT_AUTHOR_EMAIL='49699333+dependabot[bot]@users.noreply.github.com' \
  GIT_COMMITTER_EMAIL='41898282+github-actions[bot]@users.noreply.github.com' commit 'ci: update inputs'
identities HEAD^!
GIT_AUTHOR_EMAIL='fixture[other]@users.noreply.github.com' commit 'test: invalid suffix'
reject identities HEAD^!
GIT_AUTHOR_EMAIL='fixture[bot]@example.org' commit 'test: wrong domain'
reject identities HEAD^!

# A good tip must not hide an earlier bad author, even with a local mailmap.
private=fixture@example.org
base=$(git rev-parse HEAD)
GIT_AUTHOR_EMAIL=$private commit 'feat: private author'
author=$(git rev-parse --short=12 HEAD)
commit 'docs: valid tip'
printf 'Fixture <test@users.noreply.github.com> <%s>\n' "$private" > .mailmap
if identities "$base..HEAD" >report 2>&1; then exit 1; fi
grep -q "$author has a non-noreply author" report
if grep -Fq "$private" report; then exit 1; fi
identities HEAD^!

# GitHub's service committer is allowed, but merge authors still need noreply.
git switch -qc second
commit 'fix: update service'
git switch -q master
GIT_AUTHOR_EMAIL=$private GIT_COMMITTER_EMAIL=noreply@github.com git merge -q --no-ff second
if identities HEAD^! >report 2>&1; then exit 1; fi
grep -q 'non-noreply author' report
if grep -Eq 'committer|fixture@example.org' report; then exit 1; fi
GIT_COMMITTER_EMAIL=$private commit 'docs: private committer'
if identities HEAD^! >report 2>&1; then exit 1; fi
grep -q 'non-noreply committer' report
if grep -Fq "$private" report; then exit 1; fi

# Simulate a caller with an existing staged edit and explicit repository paths.
git add scripts
snapshot() {
  git show-ref
  git ls-files --stage
  git config --local --list
}
before=$(snapshot)
(
  export GIT_DIR="$PWD/.git" GIT_WORK_TREE="$PWD" GIT_INDEX_FILE="$PWD/.git/index"
  source "$root/tests/fixture.sh"
  cd "$tmp"
  git init -q -b master
  git config user.name Nested
  git -c user.email=nested@example.org commit -qm 'test: nested' --allow-empty
)
[[ $(snapshot) == "$before" ]]
echo 'Commit hook, range, identity and Git isolation tests passed.'
