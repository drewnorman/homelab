#!/usr/bin/env bash
set -euo pipefail

pattern='^(build|chore|ci|docs|feat|fix|perf|refactor|revert|style|test)(\([A-Za-z0-9._/-]+\))?!?: [^[:space:]].*'
revert='^(Revert|Reapply) ".+"$'

# Git's %s folds the opening paragraph. Validate one physical line in both modes.
first_line() {
  subject=
  while IFS= read -r subject || [[ -n $subject ]]; do
    if [[ $subject =~ [^[:space:]] ]]; then break; fi
  done
}

validate_subject() {
  local subject=$1 label=$2
  if [[ ! $subject =~ $pattern && ! $subject =~ $revert ]]; then
    cat >&2 <<MSG
Invalid conventional commit subject for $label.
Expected type: summary or type(scope): summary, optionally with ! before the colon.
Allowed types: build, chore, ci, docs, feat, fix, perf, refactor, revert, style, test
MSG
    exit 1
  fi
}

case "${1:-}" in
  --message-file)
    first_line < "${2:?missing message file}"
    # Only Git merges are exempt, just as in the history check.
    if [[ $subject == 'Merge '* ]] && git rev-parse -q --verify MERGE_HEAD >/dev/null; then
      exit 0
    fi
    validate_subject "$subject" "$2"
    ;;
  --range)
    git log --no-merges --no-show-signature --no-notes -z --format='%H%x00%B' \
      --end-of-options "${2:?missing commit range}" -- |
      while IFS= read -r -d '' commit && IFS= read -r -d '' message; do
        first_line <<<"$message"
        validate_subject "$subject" "$commit"
      done
    ;;
  *)
    echo "usage: $0 --message-file <path> | --range <rev-range>" >&2
    exit 2
    ;;
esac
