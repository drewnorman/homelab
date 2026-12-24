#!/usr/bin/env bash
set -euo pipefail

# Only tracked configuration is eligible. Never rewrite private variable files.
format() {
  git ls-files -z -- 'terraform/*.tf' 'terraform/*.tofu' 'terraform/*.tftest.hcl' 'terraform/*.tofutest.hcl' |
    xargs -0 -r tofu fmt "$@"
}
case "${1:-check}" in
  fmt) format; exit ;;
  check-fmt) format -check; exit ;;
  check) format -check ;;
  *) exit 2 ;;
esac

# Defer to any operator-provided cache or CLI configuration.
if [[ -z ${TF_PLUGIN_CACHE_DIR:-} && -z ${TF_CLI_CONFIG_FILE:-} &&
      ! -f $HOME/.tofurc && ! -f $HOME/.terraformrc &&
      ! -f ${XDG_CONFIG_HOME:-$HOME/.config}/opentofu/tofurc ]]; then
  export TF_PLUGIN_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/homelab/providers"
  mkdir -p "$TF_PLUGIN_CACHE_DIR"
fi

# Keep validation separate from each root's initialized deployment backend.
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
for root in terraform terraform/openai terraform/youtube; do
  echo "Validating $root"
  export TF_DATA_DIR="$scratch/$root"
  tofu -chdir="$root" init -backend=false -input=false -lockfile=readonly
  tofu -chdir="$root" validate
done
