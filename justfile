set dotenv-load := false
set shell := ["bash", "-euo", "pipefail", "-c"]

nix_files := "git ls-files -z -- '*.nix'"
nixfmt := nix_files + " | nix shell -f scripts/pkgs.nix nixfmt -c xargs -0 -r nixfmt"
python_env := "nix shell -f scripts/pkgs.nix python3 -c"

# List the available commands.
default:
    @just --list

# Enable this checkout's tracked Git hooks.
install-hooks:
    git config --local core.hooksPath .githooks

# Run the local checks with public examples and no deployment credentials.
check: test-commits check-guest check-tofu

# Run the privacy and guest checks shared with CI.
check-guest: check-privacy test-privacy test-operations check-nix-fmt lint check-nix

# Check a committed publication candidate without pushing or deploying.
preflight base="origin/master": (check-commits base) (check-publish base) check test-build

# Evaluate the public flake and run its deployment and service tests.
check-nix:
    bash scripts/check-nix.sh

# Build the public guest system without activating it or creating a result link.
test-build:
    nix build --no-update-lock-file --no-link ./nix#nixosConfigurations.core.config.system.build.toplevel

# Validate all OpenTofu roots without initializing their remote state.
check-tofu:
    bash scripts/check-tofu.sh

# Format tracked Nix and OpenTofu configuration.
fmt:
    {{nixfmt}} --verify
    bash scripts/check-tofu.sh fmt

# Check tracked Nix and OpenTofu formatting without editing files.
check-fmt: check-nix-fmt
    bash scripts/check-tofu.sh check-fmt

# Check Nix formatting with the formatter from the guest lockfile.
check-nix-fmt:
    {{nixfmt}} --check

# Lint tracked sources with tools pinned by the guest lockfile.
lint: lint-nix lint-shell lint-python

# Check Nix expressions and unused bindings.
lint-nix:
    {{nix_files}} | nix shell -f scripts/pkgs.nix statix -c xargs -0 -r -n1 statix check --
    {{nix_files}} | nix shell -f scripts/pkgs.nix deadnix -c xargs -0 -r deadnix --fail --

# Check shell scripts and Git hooks.
lint-shell:
    git ls-files -z -- '*.sh' '.githooks/*' | nix shell -f scripts/pkgs.nix shellcheck -c xargs -0 -r shellcheck --

# Check Python scripts and tests.
lint-python:
    git ls-files -z -- '*.py' | nix shell -f scripts/pkgs.nix ruff -c xargs -0 -r ruff check --isolated --no-cache --

# Check staged content and tracked working files independently.
check-privacy:
    nix shell -f scripts/privacy-tools.nix -c python3 -I scripts/check-privacy.py

# Merge the reviewed HEAD into master using your GitHub noreply address.
merge number:
    {{python_env}} python3 -IB scripts/merge.py {{quote(number)}}

# Check every outgoing commit and tree. Pass "full" for all ancestors of HEAD.
check-publish base="origin/master":
    nix shell -f scripts/privacy-tools.nix -c python3 -I scripts/check-privacy.py --publish {{quote(base)}}

# Check outgoing identities and Conventional Commit subjects.
check-commits base="origin/master":
    {{python_env}} python3 -I scripts/commit_identity.py {{quote(base + "..HEAD")}}
    scripts/check-conventional-commits.sh --range {{quote(base + "..HEAD")}}

# Exercise the privacy scanner and secret bootstrap in a temporary repository.
test-privacy:
    nix shell -f scripts/privacy-tools.nix -c python3 -I tests/privacy.py

# Exercise the commit hook and history validator in a temporary repository.
test-commits:
    {{python_env}} bash tests/commits.sh

# Update selected guest inputs (default nixpkgs), check and compare without deploying.
[positional-arguments]
update-system *inputs:
    bash scripts/update-system.sh "$@"

# Test operator commands against disposable fixtures.
test-operations:
    bash tests/update-system.sh
    bash tests/guest.sh
    {{python_env}} bash tests/merge.sh

# Inspect the running guest over SSH without activating a configuration.
doctor:
    bash scripts/doctor.sh

# Activate the private system on lab-core over the LAN.
deploy:
    cd nix && nix run .#deploy-core

# Activate the private system on lab-core over Tailscale.
deploy-tailscale:
    cd nix && nix run .#deploy-core-tailscale
