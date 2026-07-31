#!/usr/bin/env bash
# Creates and sops-encrypts all homelab secret files.
#
# Prerequisites:
#   1. sops installed: nix shell nixpkgs#sops nixpkgs#age nixpkgs#ssh-to-age
#   2. Your operator age key added to .sops.yaml (see instructions there)
#   3. .env populated at the repo root
#   4. After first `tofu apply`, host age keys added to .sops.yaml
#
# Re-run safely — existing encrypted files are not overwritten unless you
# pass --force.
set -euo pipefail

REPO_ROOT="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
SECRETS_DIR="$REPO_ROOT/nix/secrets"
SOPS_CONFIG="$REPO_ROOT/nix/.sops.yaml"
FORCE="${1:-}"

# ---- helpers ----------------------------------------------------------------

die()  { echo "error: $*" >&2; exit 1; }
info() { echo "==> $*"; }

require_cmd() {
  command -v "$1" &>/dev/null || die "'$1' not found — run: nix shell nixpkgs#$1"
}

require_cmd sops
require_cmd openssl

# Check .sops.yaml has been initialised (operator key placeholder replaced)
if grep -q 'REPLACE_WITH_YOUR_AGE_PUBLIC_KEY' "$SOPS_CONFIG"; then
  die ".sops.yaml still has placeholder keys. See the setup instructions inside it."
fi

# Source real secrets from .env
ENV_FILE="$REPO_ROOT/.env"
[[ -f "$ENV_FILE" ]] || die ".env not found at $REPO_ROOT"
set -a; source "$ENV_FILE"; set +a

# ---- per-file helpers -------------------------------------------------------

# encrypt_secret FILE YAML_CONTENT
# Writes plaintext YAML to FILE, encrypts it in-place with sops, then
# wipes the plaintext from disk. Skips if FILE exists unless --force.
encrypt_secret() {
  local file="$1"
  local content="$2"
  if [[ -f "$file" && "$FORCE" != "--force" ]]; then
    info "skipping $file (already exists; pass --force to overwrite)"
    return
  fi
  info "encrypting $(basename "$file")"
  echo "$content" > "$file"
  sops --encrypt --in-place "$file"
}

cd "$SECRETS_DIR"

# ---- edge -------------------------------------------------------------------
# Cloudflare DNS API token for nginx/security.acme DNS-01 challenges.
# Value must be in KEY=VALUE format (systemd EnvironmentFile).

if [[ -f edge.yaml && "$FORCE" != "--force" ]]; then
  info "skipping edge.yaml (already exists; pass --force to overwrite)"
else
  : "${CLOUDFLARE_DNS_API_TOKEN:?CLOUDFLARE_DNS_API_TOKEN not set in .env}"
  : "${TAILSCALE_AUTH_KEY:?TAILSCALE_AUTH_KEY not set in .env}"
  : "${SLACK_WEBHOOK_URL:?SLACK_WEBHOOK_URL not set in .env}"

  encrypt_secret edge.yaml "$(cat <<EOF
cloudflare-dns-api-token: "CLOUDFLARE_DNS_API_TOKEN=${CLOUDFLARE_DNS_API_TOKEN}"
tailscale-auth-key: "${TAILSCALE_AUTH_KEY}"
slack-webhook-url: "${SLACK_WEBHOOK_URL}"
EOF
)"
fi

# ---- lldap ------------------------------------------------------------------

if [[ -f lldap.yaml && "$FORCE" != "--force" ]]; then
  info "skipping lldap.yaml (already exists; pass --force to overwrite)"
else
  if [[ -z "${LLDAP_ADMIN_PASSWORD:-}" ]]; then
    read -rsp "LLDAP admin password (will also be used as Authelia bind password): " LLDAP_ADMIN_PASSWORD
    echo
  fi
  [[ -n "$LLDAP_ADMIN_PASSWORD" ]] || die "LLDAP_ADMIN_PASSWORD must not be empty"

  if [[ -z "${LLDAP_USER_PRIMARY_PASSWORD:-}" ]]; then
    read -rsp "Password for LLDAP user 'primary': " LLDAP_USER_PRIMARY_PASSWORD
    echo
  fi
  [[ -n "$LLDAP_USER_PRIMARY_PASSWORD" ]] || die "LLDAP_USER_PRIMARY_PASSWORD must not be empty"

  if [[ -z "${LLDAP_USER_SECONDARY_PASSWORD:-}" ]]; then
    read -rsp "Password for LLDAP user 'secondary': " LLDAP_USER_SECONDARY_PASSWORD
    echo
  fi
  [[ -n "$LLDAP_USER_SECONDARY_PASSWORD" ]] || die "LLDAP_USER_SECONDARY_PASSWORD must not be empty"

  LLDAP_JWT_SECRET=$(openssl rand -hex 32)

  encrypt_secret lldap.yaml "$(cat <<EOF
lldap-jwt-secret: "${LLDAP_JWT_SECRET}"
lldap-admin-password: "${LLDAP_ADMIN_PASSWORD}"
lldap-user-primary-password: "${LLDAP_USER_PRIMARY_PASSWORD}"
lldap-user-secondary-password: "${LLDAP_USER_SECONDARY_PASSWORD}"
EOF
)"
fi

# ---- authelia ---------------------------------------------------------------

if [[ -f authelia.yaml && "$FORCE" != "--force" ]]; then
  info "skipping authelia.yaml (already exists; pass --force to overwrite)"
else
  if [[ -z "${LLDAP_ADMIN_PASSWORD:-}" ]]; then
    read -rsp "LLDAP admin password (will also be used as Authelia bind password): " LLDAP_ADMIN_PASSWORD
    echo
  fi
  [[ -n "$LLDAP_ADMIN_PASSWORD" ]] || die "LLDAP_ADMIN_PASSWORD must not be empty"

  AUTHELIA_JWT_SECRET=$(openssl rand -hex 32)
  AUTHELIA_SESSION_SECRET=$(openssl rand -hex 32)
  AUTHELIA_STORAGE_ENCRYPTION_KEY=$(openssl rand -hex 32)

  encrypt_secret authelia.yaml "$(cat <<EOF
authelia-jwt-secret: "${AUTHELIA_JWT_SECRET}"
authelia-session-secret: "${AUTHELIA_SESSION_SECRET}"
authelia-storage-encryption-key: "${AUTHELIA_STORAGE_ENCRYPTION_KEY}"
authelia-lldap-password: "${LLDAP_ADMIN_PASSWORD}"
EOF
)"
fi

# ---- Open WebUI -------------------------------------------------------------

if [[ -f open-webui.yaml && "$FORCE" != "--force" ]]; then
  info "skipping open-webui.yaml (already exists; pass --force to overwrite)"
else
  OPEN_WEBUI_SECRET_KEY=$(openssl rand -hex 32)

  encrypt_secret open-webui.yaml "$(cat <<EOF
openai-api-key: "replace-with-project-service-account-key"
open-webui-secret-key: "${OPEN_WEBUI_SECRET_KEY}"
EOF
)"
  info "run scripts/bootstrap-openai-key.sh after applying terraform/openai"
fi

# ---- qbittorrent ------------------------------------------------------------
# Paste your Proton VPN WireGuard config when prompted (the full [Interface]/
# [Peer] block as plain text, not base64). Press Ctrl-D when done.

if [[ ! -f qbittorrent.yaml || "$FORCE" == "--force" ]]; then
  info "Paste your Proton VPN WireGuard config (Ctrl-D to finish):"
  WG_CONFIG=$(cat)
  encrypt_secret qbittorrent.yaml "$(cat <<EOF
protonvpn-wireguard-config: |
$(echo "$WG_CONFIG" | sed 's/^/  /')
EOF
)"
else
  info "skipping qbittorrent.yaml (already exists; pass --force to overwrite)"
fi

info "done — all secrets encrypted in $SECRETS_DIR"
info "Next: add host age keys to .sops.yaml, then run: sops updatekeys <file>.yaml"
