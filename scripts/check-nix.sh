#!/usr/bin/env bash
set -euo pipefail

# Some Nix versions evaluate these derivations but run zero flake checks.
nix flake check --no-update-lock-file "$@" --no-build ./nix
checks=$(nix eval --no-update-lock-file "$@" --json ./nix#checks.x86_64-linux --apply builtins.attrNames |
  jq -er '.[] | "./nix#checks.x86_64-linux.\(.)"')
mapfile -t targets <<<"$checks"
nix build --no-update-lock-file "$@" --no-link "${targets[@]}"
