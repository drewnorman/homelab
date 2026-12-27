# shellcheck shell=bash
# Source before any Git operation, including git init. A hook can export the
# caller's working tree, object database, index and configuration to children.
for name in "${!GIT_@}"; do unset "$name"; done
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
