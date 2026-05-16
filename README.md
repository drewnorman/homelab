# Homelab OpenTofu

This directory provisions a small Proxmox homelab optimized for a single 16 GB laptop host:

- `lab-adguard` as a lightweight LXC for AdGuard Home
- `lab-edge` as a lightweight LXC for reverse proxy and browser-trusted local HTTPS
- `lab-docker` as a general-purpose VM for non-critical Docker Compose services
- `lab-jellyfin` as a lean LXC with optional host bind-mounted media storage
- `lab-nix` as an always-running NixOS LXC for SSH-accessible lab work

The checked-in defaults target the existing Proxmox node `hypervisor` at `192.0.2.19` on `192.0.2.0/24`. The Proxmox host IP is managed outside this project and is not changed by Terraform.

## Prerequisites

- OpenTofu installed locally
- A Proxmox API token with permissions to create LXCs and, if enabled, VMs
- Debian and NixOS LXC templates already available in Proxmox storage
- A bootstrappable VM template only if `enable_docker_host = true`
- A `.env` file exporting secret `TF_VAR_*` values plus `TF_VAR_ssh_public_key`

## Secrets

Create `.env` from `.env.example` and load it before running OpenTofu:

```sh
cp .env.example .env
cp terraform.tfvars.example terraform.tfvars
set -a
source .env
set +a
```

Keep bcrypt hashes in single quotes in `.env`, for example
`ADGUARD_ADMIN_PASSWORD_BCRYPT='$2b$10$...'`. Unquoted bcrypt hashes are
changed by the shell when `.env` is sourced because `$2b`, `$10`, and similar
segments are treated as parameter expansions.

Provisioned guests are expected to be managed over SSH keys only. `TF_VAR_ssh_public_key` is injected during provisioning as the launch/bootstrap key. After a guest exists, use a per-host SSH key named `~/.ssh/<user>@<fqdn>` for normal connections and Ansible runs.

## Usage

Update `terraform.tfvars` for your node name, storage names, template IDs, and static IPs, then run:

```sh
tofu init
tofu fmt
tofu validate
tofu plan
tofu apply
```

For the current `hypervisor` host, the default managed guest addresses are:

- `lab-adguard`: `192.0.2.20`
- `lab-edge`: `192.0.2.21`
- `lab-jellyfin`: `192.0.2.26`
- `lab-arr`: disabled until `enable_arr_stack = true`
- `lab-qbittorrent-vpn`: disabled until `enable_qbittorrent_vpn = true`
- `lab-nix`: `192.0.2.29`
- `lab-docker`: disabled until `enable_docker_host = true` and `vm_template_id` is set

An existing unmanaged container named `adguard` may coexist with these resources. Terraform only manages guests present in its state.

## Service split

- `lab-adguard`: AdGuard Home only
- `lab-edge`: reverse proxy and browser-trusted wildcard HTTPS
- `lab-docker`: non-critical self-hosted apps
- `lab-jellyfin`: Jellyfin and a bind-mounted media path from the Proxmox host
- `lab-arr`: Radarr, Sonarr, Prowlarr, Bazarr, and Byparr
- `lab-qbittorrent-vpn`: qBittorrent with BitTorrent traffic bound to Proton VPN
- `lab-nix`: NixOS LXC for SSH-accessible lab work

For local-only HTTPS:

- AdGuard rewrites `*.lab.example.org` to `lab-edge`
- Caddy in `lab-edge` serves `*.lab.example.org` with a public Let's Encrypt wildcard certificate
- only hosts explicitly listed in the Caddy config are proxied
- nothing needs to be exposed on your router

Friendly service names are preferred for day-to-day use:

- `watch.lab.example.org` for Jellyfin
- `movies.lab.example.org` for Radarr
- `tv.lab.example.org` for Sonarr
- `search.lab.example.org` or `indexers.lab.example.org` for Prowlarr
- `subtitles.lab.example.org` for Bazarr
- `downloads.lab.example.org` or `torrents.lab.example.org` for qBittorrent

The app-native names such as `jellyfin.lab.example.org`, `radarr.lab.example.org`, `sonarr.lab.example.org`, `prowlarr.lab.example.org`, `bazarr.lab.example.org`, and `qbittorrent.lab.example.org` remain valid aliases.

The wildcard certificate is issued with DNS-01 validation through Cloudflare using `lego`. DNS-01 proves ownership by creating temporary `_acme-challenge.lab.example.org` TXT records, so ports 80 and 443 do not need to be exposed publicly.

### Browser-Trusted HTTPS

The domain `example.org` is hosted on Cloudflare DNS. Let `lab-edge` issue and renew the trusted certificate with Cloudflare's API:

1. In Cloudflare, create an API token with Zone:Read and DNS:Edit for `example.org`.
2. Set `EDGE_ACME_EMAIL`, `CLOUDFLARE_DNS_API_TOKEN`, `CLOUDFLARE_API_TOKEN`, and the matching `TF_VAR_...` export in `.env`, then source `.env` before running OpenTofu or Ansible.

```sh
export EDGE_ACME_EMAIL="primary@example.org"
export CLOUDFLARE_DNS_API_TOKEN="replace-me"
export CLOUDFLARE_API_TOKEN="${CLOUDFLARE_DNS_API_TOKEN}"
export TF_VAR_cloudflare_api_token="${CLOUDFLARE_DNS_API_TOKEN}"
```

No permanent public `A`, `AAAA`, or `CNAME` record is required for `*.lab.example.org` as long as access stays LAN-only. AdGuard keeps resolving `*.lab.example.org` to `lab-edge` internally. `lego` will create and remove temporary TXT records under:

```text
_acme-challenge.lab.example.org
```

The certificate state is stored on `lab-edge` under `/var/lib/lego/`. The active certificate and key are copied to `/etc/caddy/certs/` with permissions Caddy can read. A systemd timer named `lego-edge-cert-renew.timer` renews the certificate daily when it is close to expiry and reloads Caddy after renewal.

OpenTofu can manage public Cloudflare DNS records. The checked-in example includes CAA records allowing Let's Encrypt to issue for `example.org`, `lab.example.org`, and `*.lab.example.org`; keep `enable_cloudflare_dns = false` until Cloudflare API credentials are configured. If `cloudflare_zone_id` is left empty, OpenTofu looks up the `example.org` zone by name.

The Ansible edge role requests a certificate for both `lab.example.org` and `*.lab.example.org`, copies it to `/etc/caddy/certs/`, and fails the run if the active certificate does not include both names.

Additional app hostnames should be added to `edge_extra_services` in [ansible/inventory/group_vars/all.yml]($HOME/ansible/inventory/group_vars/all.yml:1). The wildcard DNS rewrite means any `*.lab.example.org` hostname will already resolve to `lab-edge`; you only need to tell Caddy which upstream each hostname should proxy to.

### Remote Access with Tailscale

This lab uses Tailscale on `lab-edge` for private remote access without router port forwards or a static ISP IP. `lab-edge` advertises four narrow subnet routes by default:

- `192.0.2.20/32` for AdGuard split DNS
- `192.0.2.21/32` for the Caddy edge proxy
- `192.0.2.26/32` for Jellyfin (direct streaming, bypasses Caddy)
- `192.0.2.29/32` for the Nix host

OpenTofu can manage the Tailscale admin-console pieces through the official Tailscale provider. Set a Tailscale API token outside source control:

```sh
export TF_VAR_tailscale_api_key="tskey-api-..."
export TF_VAR_tailscale_tailnet="-"
```

Then enable the tailnet-wide settings:

```hcl
enable_tailscale_management = true
```

The first OpenTofu apply will generate an auth key, enable MagicDNS, and configure split DNS for `lab.example.org` to use AdGuard at `192.0.2.20`. Export the generated key before running Ansible:

```sh
export TAILSCALE_AUTH_KEY="$(tofu output -raw tailscale_edge_auth_key)"
```

If you prefer not to let OpenTofu generate the auth key, create one in the Tailscale admin console and export it manually:

```sh
export TAILSCALE_AUTH_KEY="tskey-auth-..."
```

The Proxmox role grants `/dev/net/tun` to the `lab-edge` LXC and reboots that container only when the TUN config changes. The Tailscale role installs the Tailscale Debian package, enables IP forwarding, starts `tailscaled`, and runs `tailscale up` with the advertised routes.

After the first Ansible run, `lab-edge` should be joined to the tailnet. Enable device management and apply OpenTofu again:

```hcl
enable_tailscale_edge_device_management = true
```

That second apply approves the advertised `/32` subnet routes for AdGuard, Caddy, Jellyfin, and the Nix host, and disables key expiry for `lab-edge`.

Once approved, remote clients connected to your tailnet should resolve `jellyfin.lab.example.org`, `movies.lab.example.org`, `downloads.lab.example.org`, and other configured lab hosts through AdGuard, then reach Caddy on `lab-edge` over the Tailscale route.

### qBittorrent over Proton VPN

Set `enable_qbittorrent_vpn = true` to create `lab-qbittorrent-vpn`. When the Arr stack is enabled, Radarr and Sonarr use that LXC as their qBittorrent download client instead of running qBittorrent locally.

Export a Proton VPN Plus WireGuard config before running Ansible. The config should be a P2P-capable Proton server config encoded as base64:

```sh
export PROTONVPN_WIREGUARD_CONFIG_B64="$(base64 -w0 ~/Downloads/protonvpn-wireguard.conf)"
```

The qBittorrent role installs WireGuard, nftables, and qBittorrent; writes the Proton config to `/etc/wireguard/wg0.conf`; starts `wg-quick@wg0`; and installs an nftables kill switch. LAN traffic to `192.0.2.0/24` remains allowed so `lab-edge`, Radarr, and Sonarr can reach the qBittorrent WebUI/API, while internet-bound traffic is only allowed through `wg0`. qBittorrent binds to `wg0` and listens on `qbittorrent_listen_port`, defaulting to `6881`.

If you enable Proton port forwarding, set `qbittorrent_listen_port` to the currently forwarded port before running the qBittorrent role. Proton can rotate forwarded ports between VPN sessions, so fully automatic port refresh should be added separately if you rely on inbound peer connectivity.

Remote access still flows through Tailscale on `lab-edge`:

```text
remote client -> Tailscale -> lab-edge Caddy -> lab-qbittorrent-vpn:8080
```

Do not install Tailscale on `lab-qbittorrent-vpn` unless you want direct tailnet access to that host. The default design keeps one Tailscale ingress point and uses Caddy for `downloads.lab.example.org`.

### Nix Host

The Nix host reserves `lab-nix` at `192.0.2.29` and `nix.lab.example.org`. When `enable_nix_host = true`, OpenTofu creates an always-running NixOS LXC from `nix_lxc_template_file_id` and includes a `[nix]` Ansible inventory group.

This host is intended for LAN SSH access, not HTTP proxying. AdGuard resolves `nix.lab.example.org` directly to `192.0.2.29`, so you can connect with:

```sh
ssh -i ~/.ssh/secondary@example.org -o IdentitiesOnly=yes secondary@example.org
```

The intended flake target is:

```text
https://github.com/example/nix-config#lab-nix
```

OpenTofu downloads the NixOS Proxmox LXC template from Hydra into Proxmox storage when `manage_nix_lxc_template = true`. The configured template file ID is `local:vztmpl/nixos-lxc-lab-nix.tar.xz`.

The local `../nixos-configs` repository also defines the NixOS container configuration and exposes a `lab-nix-lxc-template` package if you need a custom template later:

```sh
cd ../nixos-configs
nix build .#lab-nix-lxc-template
scp -F /dev/null -i ~/.ssh/root@192.0.2.19 -o IdentitiesOnly=yes result/tarball/nixos-system-x86_64-linux.tar.xz root@192.0.2.19:/var/lib/vz/template/cache/nixos-lxc-lab-nix.tar.xz
```

## Ansible

`tofu output ansible_inventory` prints an inventory snippet you can save or feed into a follow-on Ansible workflow after the guests are provisioned.

### Ansible Usage

After `tofu apply`, render inventory from state:

```sh
./scripts/render-ansible-inventory.sh
```

For the upstream NixOS LXC template, bootstrap the `primary` SSH user with raw
Ansible before using the per-host key:

```sh
cd ansible
ANSIBLE_HOME=../.ansible ANSIBLE_LOCAL_TEMP=../.ansible/tmp ../.venv/bin/ansible-playbook playbooks/nix_ssh.yml
```

If you need a static example instead of rendering from OpenTofu, copy `ansible/inventory/hosts.ini.example` to `ansible/inventory/hosts.ini` and edit it manually.

Export any runtime secrets before running the playbook:

```sh
ansible-galaxy collection install -r ansible/requirements.yml
export ADGUARD_ADMIN_PASSWORD_BCRYPT='$2b$10$replace-with-bcrypt-hash'
export EDGE_ACME_EMAIL="primary@example.org"
export CLOUDFLARE_DNS_API_TOKEN="replace-me"
export CLOUDFLARE_API_TOKEN="${CLOUDFLARE_DNS_API_TOKEN}"
export TF_VAR_cloudflare_api_token="${CLOUDFLARE_DNS_API_TOKEN}"
```

Ansible derives per-host private keys from `inventory_hostname`, `ansible_user`, `homelab_name`, and `homelab_domain`, producing names like `~/.ssh/secondary@example.org` or `~/.ssh/secondary@example.org`. Terraform still injects `TF_VAR_ssh_public_key` during provisioning; the per-host keys are for post-launch access.

Create local per-host keys whenever you add a host or regenerate inventory:

```sh
ANSIBLE_HOME=../.ansible ANSIBLE_LOCAL_TEMP=../.ansible/tmp ../.venv/bin/ansible-playbook playbooks/ssh_keys.yml
```

To also install those keys on already-launched hosts, run the same playbook with `install_per_host_ssh_keys=true`. If the new per-host key is not installed yet, pass the existing bootstrap key:

```sh
ANSIBLE_HOME=../.ansible ANSIBLE_LOCAL_TEMP=../.ansible/tmp ../.venv/bin/ansible-playbook playbooks/ssh_keys.yml -e install_per_host_ssh_keys=true -e bootstrap_private_key_file=~/.ssh/root@192.0.2.19
```

Then connect with that host's matching key:

```sh
ssh -i ~/.ssh/secondary@example.org -o IdentitiesOnly=yes secondary@example.org
```

To generate the AdGuard password hash on a machine with `htpasswd` available:

```sh
htpasswd -bnBC 10 "" 'your-password' | tr -d ':\n'
```

Then run:

```sh
uv venv .venv
UV_CACHE_DIR=.uv-cache uv pip install ansible
cd ansible
ANSIBLE_HOME=../.ansible ANSIBLE_LOCAL_TEMP=../.ansible/tmp ../.venv/bin/ansible-galaxy collection install -r requirements.yml
ANSIBLE_HOME=../.ansible ANSIBLE_LOCAL_TEMP=../.ansible/tmp ../.venv/bin/ansible-playbook playbooks/site.yml
```

The `ANSIBLE_HOME` and `ANSIBLE_LOCAL_TEMP` values keep generated Ansible files inside this project directory.

### What Ansible Configures

- `common`: base packages, timezone, and guest agent
- `adguard`: AdGuard Home installation plus a generated config
- `edge`: Caddy for local wildcard HTTPS and proxying
- `docker_host`: Docker Engine and a compose root for non-critical apps
- `jellyfin`: Jellyfin package install and media directories

## Jellyfin Storage Model

Jellyfin now runs as an unprivileged LXC sized for mostly direct-play streaming rather than a larger VM.

- Root filesystem is sized by `jellyfin_lxc_disk_size_gb` on `lxc_storage`; the example value is 16 GiB
- Media stays on the Proxmox host, optionally on an external SSD
- Set `jellyfin_media_bind_mount_host_path` to bind-mount that host path into the container at `/mnt/media`

When no bind mount is configured, Jellyfin stores media on the container root filesystem. Increase `jellyfin_lxc_disk_size_gb` to grow that filesystem in place; do not decrease it unless you have migrated the data elsewhere.

Suggested pattern for an external SSD:

1. Mount the SSD on the Proxmox host with a stable path such as `/mnt/media`.
2. Set `jellyfin_media_bind_mount_host_path = "/mnt/media"` in `terraform.tfvars`.
3. Keep Jellyfin metadata and config inside the container, while treating the mounted media path as the library source.

Because the container is unprivileged, make sure the mounted media path is readable by the container. World-readable media files are the simplest option for a read-mostly library.
