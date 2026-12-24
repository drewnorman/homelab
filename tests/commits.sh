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
echo 'Commit hook, range and Git isolation tests passed.'
