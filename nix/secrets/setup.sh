#!/usr/bin/env bash
# Bootstrap the four service secrets from a trusted local .env and prompts.
# --force regenerates keys and updates managed fields. It requires decryption access.
set -euo pipefail
umask 077

case "$*" in
  ""|--force) ;;
  *) echo "Usage: $0 [--force]" >&2; exit 2 ;;
esac

root="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
cd "$root/nix"
set -a
# shellcheck source=/dev/null
source "$root/.env"
set +a
exec python3 -I secrets/bootstrap.py "$@"
