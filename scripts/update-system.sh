#!/usr/bin/env bash
set -euo pipefail

exec 9<nix/flake.nix
flock -n 9 || { echo "Another update is running." >&2; exit 1; }
lock=nix/flake.lock
if ! git ls-files --error-unmatch -- "$lock" >/dev/null ||
  ! git diff --quiet -- "$lock" || ! git diff --cached --quiet -- "$lock"; then
  echo "Start with a clean, tracked $lock (including the index)." >&2
  exit 1
fi
if (($# == 0)); then set -- nixpkgs; fi
for input in "$@"; do
  if [[ $input == -* ]] || ! jq -e --arg name "$input" '.nodes[.root].inputs | has($name)' "$lock" >/dev/null; then
    echo "Unknown root flake input: $input" >&2
    exit 2
  fi
done

# Keep the candidate on the same filesystem for the final atomic rename.
scratch=$(mktemp -d "$PWD/nix/.update.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
original="$scratch/original.lock"
candidate="$scratch/candidate.lock"
cp "$lock" "$original"

system=./nix#nixosConfigurations.core.config.system.build.toplevel
nix build --no-update-lock-file --reference-lock-file "$original" --out-link "$scratch/before" "$system"
nix flake update "$@" --flake ./nix --reference-lock-file "$original" --output-lock-file "$candidate"
if cmp -s "$original" "$candidate"; then
  echo "Selected inputs are already current."
  exit 0
fi
bash scripts/check-nix.sh --reference-lock-file "$candidate"
nix build --no-update-lock-file --reference-lock-file "$candidate" --out-link "$scratch/after" "$system"
nix store diff-closures "$scratch/before" "$scratch/after"

if ! git diff --cached --quiet -- "$lock" || ! cmp -s "$lock" "$original"; then
  echo "$lock changed during the update. Keeping your edits." >&2
  exit 1
fi
mv -T "$candidate" "$lock"
echo "Review the proposed changes with git diff -- $lock"
