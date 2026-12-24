#!/usr/bin/env bash
set -euo pipefail

source tests/fixture.sh
mkdir "$tmp"/{nix,scripts,bin}
cp justfile "$tmp"
cp scripts/{update-system,check-nix}.sh "$tmp/scripts"
cp nix/flake.{nix,lock} "$tmp/nix"
cd "$tmp"
export PATH="$tmp/bin:$PATH"
git init -q
git add nix
git -c user.name=Fixture -c user.email=test@users.noreply.github.com commit -qm 'test: baseline'

cat > bin/nix <<'STUB'
#!/usr/bin/env bash
set -eu
echo "$*" >> calls
case "$1 $2" in
  'build --no-update-lock-file')
    if [[ $* == *'/before '* && ${SCENARIO:-} == baseline ]]; then
      echo 'independent edit' > nix/flake.lock
      exit 1
    fi ;;
  'flake update')
    [[ ${*: -2:1} == --output-lock-file ]]
    echo 'candidate' > "${!#}" ;;
  'flake check') [[ ${SCENARIO:-} != failed-check ]] ;;
  'eval --no-update-lock-file') echo '["example"]' ;;
  'store diff-closures')
    if [[ ${SCENARIO:-} == concurrent ]]; then echo 'independent edit' > nix/flake.lock; fi ;;
  *) exit 2 ;;
esac
STUB
chmod +x bin/nix

reject() {
  if just update-system "$@" >/dev/null 2>&1; then
    echo "Unexpected update success: $*" >&2
    exit 1
  fi
}

reject unknown
reject --option
test ! -e calls
SCENARIO=failed-check reject
git diff --exit-code HEAD -- nix/flake.lock
grep -q '^flake update nixpkgs --flake ./nix ' calls
for scenario in baseline concurrent; do
  SCENARIO=$scenario reject
  grep -qx 'independent edit' nix/flake.lock
  git restore nix/flake.lock
done
: > calls
just update-system deploy-rs sops-nix
grep -q '^flake update deploy-rs sops-nix --flake ./nix ' calls
test "$(grep -c -- '--reference-lock-file [^ ]*/candidate.lock' calls)" = 4
grep -qx 'candidate' nix/flake.lock
mv calls previous
reject
git add nix/flake.lock
reject
test ! -e calls
echo 'Update selection, candidate validation and lockfile preservation tests passed.'
