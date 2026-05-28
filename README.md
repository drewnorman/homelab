# Homelab OpenTofu

This repo is migrating from many NixOS LXCs to one consolidated NixOS VM:

- `lab-core` as a NixOS VM for DNS, reverse proxy, TLS, Tailscale, auth, monitoring, media apps, and downloads
- declarative service configuration only; old service state is intentionally not migrated
- external SSD media/download content is left untouched and can be mounted into the VM later

The legacy LXC resources are still present so the active AdGuard DNS container can remain online while `lab-core` is built and validated on a temporary IP.

The checked-in defaults target the existing Proxmox node `hypervisor` at `192.0.2.19` on `192.0.2.0/24`. The Proxmox host IP is managed outside this project and is not changed by Terraform.

## Architecture

The target control plane is intentionally split by ownership:

- OpenTofu owns Proxmox resources: the `lab-core` VM, VMID, CPU, memory, disk, network address, and provider-managed DNS or tailnet settings.
- NixOS owns guest configuration: users, services, secrets, firewall rules, app settings, and package state.
- deploy-rs is the NixOS deployment path. Host self-upgrade is disabled by default so deploy failures have one primary control loop to inspect.

The legacy LXC layout remains in the repo for rollback and reference during migration.

## Prerequisites

- OpenTofu installed locally
- A Proxmox API token with permissions to create VMs and legacy LXCs
- A NixOS cloud-init VM template in Proxmox for `lab-core`
- NixOS LXC templates only if continuing to manage the legacy LXC resources
- A local `.env` file exporting secret `TF_VAR_*` values plus `TF_VAR_ssh_public_key`

## Secrets

Create a local `.env` and load it before running OpenTofu:

```sh
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
$EDITOR .env
set -a
source .env
set +a
```

Provisioned guests are managed over SSH keys only. `TF_VAR_ssh_public_key` is injected during provisioning as the launch/bootstrap key, and deploy-rs uses that key to connect as `root`.

## Usage

Build the NixOS Proxmox template image locally with Podman:

```sh
bash scripts/nix/build-proxmox-template.sh
```

The Proxmox image build uses QEMU and normally needs `/dev/kvm` on the build machine. If that is not available locally, run the build script on a Linux machine with KVM support.

Copy the generated `.vma.zst` image and import script to the Proxmox host:

```sh
scp nix/artifacts/proxmox-template/*.vma.zst root@192.0.2.19:/root/
scp scripts/proxmox/import-nixos-template.sh root@192.0.2.19:/root/
ssh root@192.0.2.19
./import-nixos-template.sh /root/*.vma.zst
```

The import script defaults to VMID `9000`, storage `local-lvm`, and bridge `vmbr0`. Override those with environment variables when needed:

```sh
TEMPLATE_VMID=9001 STORAGE=local-lvm BRIDGE=vmbr0 ./import-nixos-template.sh /root/*.vma.zst
```

Update `terraform/terraform.tfvars` for your node name, storage names, template VMID, and static IPs. To build the new VM without touching router DNS, set:

```hcl
enable_core_vm         = true
core_vm_template_vm_id = 9000
core_vm_ip             = "192.0.2.25"
```

Then run:

```sh
cd terraform
tofu init
tofu fmt
tofu validate
tofu plan
tofu apply
```

After OpenTofu provisions `lab-core`, deploy the consolidated NixOS host:

```sh
cd nix
nix run .#deploy-core
```

Legacy one-off host deploys remain available while the old LXCs exist:

```sh
nix run .#deploy-rs -- .#arr
nix run .#deploy-rs -- .#qbittorrent
```

For the current `hypervisor` host, the default managed addresses are:

- `lab-core`: `192.0.2.25` during validation; cut over to `192.0.2.20` after stopping the old AdGuard LXC
- `lab-adguard`: `192.0.2.20`
- `lab-edge`: `192.0.2.21`
- `lab-monitoring`: `192.0.2.22`
- `lab-authelia`: `192.0.2.23`
- `lab-lldap`: `192.0.2.24`
- `lab-jellyfin`: `192.0.2.26`
- `lab-arr`: disabled until `enable_arr_stack = true`
- `lab-qbittorrent`: disabled until `enable_qbittorrent = true`

An existing unmanaged container named `adguard` may coexist with these resources. Terraform only manages guests present in its state.

## Single-VM Migration

The migration is a rebuild, not a state migration:

1. Provision `lab-core` on `192.0.2.25`.
2. Add the `lab-core` host age recipient to the reused sops secrets:

   ```sh
   cd nix
   ssh-keyscan -t ed25519 192.0.2.25 | ssh-to-age
   $EDITOR .sops.yaml
   sops updatekeys secrets/edge.yaml
   sops updatekeys secrets/lldap.yaml
   sops updatekeys secrets/authelia.yaml
   ```

   Add the new `lab-core` key to the `edge.yaml`, `lldap.yaml`, and `authelia.yaml` creation rules because the consolidated VM reads all three files.

3. Deploy `nix#core`.
4. Test DNS directly against the temporary IP:

   ```sh
   dig @192.0.2.25 google.com
   dig @192.0.2.25 lab.example.org
   dig @192.0.2.25 jellyfin.lab.example.org
   ```

5. Confirm AdGuard's declarative blocklists, custom rules, and wildcard rewrites are present. The temporary VM config serves nginx over HTTP only and leaves SSO enforcement off for proxied apps; set `enableTls = true` in [nix/hosts/core/default.nix]($HOME/nix/hosts/core/default.nix:6) after the DNS cutover when you are ready for ACME to issue the wildcard certificate and enable Authelia enforcement.
6. Stop the old AdGuard LXC at `192.0.2.20`.
7. Change both `terraform.core_vm_ip` and `nix/lib/hosts.nix` for `core.ip` to `192.0.2.20`, and set `allow_core_vm_adguard_ip_cutover = true`.
8. Apply OpenTofu or update the VM IP, then redeploy/reboot `lab-core`.
9. Verify DNS at the router's unchanged DNS target:

   ```sh
   dig @192.0.2.20 google.com
   dig @192.0.2.20 lab.example.org
   ```

10. Stop the remaining LXCs after the core VM is working.

The external SSD currently used by Jellyfin and the Arr stack should not be copied or reformatted. Mount it into the VM later at `/srv/media` and, if desired, `/srv/downloads`.

### VM Template Assumptions

The `core` NixOS host defaults are recorded in [nix/lib/hosts.nix]($HOME/nix/lib/hosts.nix:2):

- network interface: `ens18`
- boot device: `/dev/sda`
- root filesystem: `/dev/disk/by-label/nixos`
- root filesystem type: `ext4`

If the Proxmox template uses different names, update those host metadata fields before deploying `.#core`.

## Target Service Split

`lab-core` runs these roles on one NixOS VM:

- AdGuard Home for router-facing DNS on port 53
- nginx and ACME for local HTTPS
- Tailscale for remote private access
- Authelia and LLDAP for auth
- Grafana, Prometheus, Alertmanager, and node exporter for monitoring
- Jellyfin, Radarr, Sonarr, Prowlarr, Bazarr, and qBittorrent

The old per-service LXC split remains below as legacy reference during cutover:

- `lab-adguard`: AdGuard Home only
- `lab-edge`: reverse proxy and browser-trusted wildcard HTTPS
- `lab-monitoring`: Grafana, Prometheus, Alertmanager, and the central node dashboard
- `lab-authelia`: SSO and forward auth
- `lab-lldap`: LDAP user directory
- `lab-jellyfin`: Jellyfin and a bind-mounted media path from the Proxmox host
- `lab-arr`: Radarr, Sonarr, Prowlarr, Bazarr, and Byparr
- `lab-qbittorrent`: qBittorrent

For local-only HTTPS:

- AdGuard rewrites `*.lab.example.org` to `lab-core`
- nginx in `lab-core` serves `*.lab.example.org` with a public Let's Encrypt wildcard certificate
- only hosts explicitly listed in the nginx virtual host config are proxied
- nothing needs to be exposed on your router

Friendly service names are preferred for day-to-day use:

- `lab.example.org` or `grafana.lab.example.org` for Grafana
- `prometheus.lab.example.org` for Prometheus
- `alerts.lab.example.org` for Alertmanager
- `watch.lab.example.org` for Jellyfin
- `movies.lab.example.org` for Radarr
- `tv.lab.example.org` for Sonarr
- `search.lab.example.org` or `indexers.lab.example.org` for Prowlarr
- `subtitles.lab.example.org` for Bazarr
- `downloads.lab.example.org` or `torrents.lab.example.org` for qBittorrent

The app-native names such as `jellyfin.lab.example.org`, `radarr.lab.example.org`, `sonarr.lab.example.org`, `prowlarr.lab.example.org`, `bazarr.lab.example.org`, and `qbittorrent.lab.example.org` remain valid aliases.

### Monitoring

In the target VM layout, `lab-core` runs Grafana, Prometheus, Alertmanager, and node exporter locally. The old `lab-monitoring` notes below apply only to the legacy LXC layout.

`lab-monitoring` runs Grafana on port `3000`, Prometheus on port `9090`, and Alertmanager on port `9093`. Every NixOS host enables the Prometheus node exporter on port `9100`, and the monitoring host scrapes the always-on hosts from [nix/lib/hosts.nix]($HOME/nix/lib/hosts.nix:1). Optional Arr and qBittorrent hosts are excluded from the default scrape set until those LXCs are enabled.

Grafana is the default dashboard at `https://lab.example.org` and is also available at `https://grafana.lab.example.org`. Prometheus and Alertmanager are proxied through nginx at `https://prometheus.lab.example.org` and `https://alerts.lab.example.org`; these routes use the same Authelia forward-auth guard as the other internal admin tools.

The provisioned dashboard covers host availability, CPU, memory, root filesystem usage, and load average. Prometheus includes initial alerts for node exporter outages, high memory usage, and root filesystem usage over 85%. The default Alertmanager receiver is intentionally a no-op until a notification target is added.

The wildcard certificate is issued with DNS-01 validation through Cloudflare using NixOS `security.acme`. DNS-01 proves ownership by creating temporary `_acme-challenge.lab.example.org` TXT records, so ports 80 and 443 do not need to be exposed publicly.

### Browser-Trusted HTTPS

The domain `example.org` is hosted on Cloudflare DNS. In the target VM layout, `lab-core` can issue and renew the trusted certificate with Cloudflare's API. TLS is disabled in the temporary validation config so first deploys do not block on ACME while the old DNS service is still active; enable it after cutover by changing `enableTls` in [nix/hosts/core/default.nix]($HOME/nix/hosts/core/default.nix:6).

1. In Cloudflare, create an API token with Zone:Read and DNS:Edit for `example.org`.
2. Set `EDGE_ACME_EMAIL`, `CLOUDFLARE_DNS_API_TOKEN`, `CLOUDFLARE_API_TOKEN`, and the matching `TF_VAR_...` export in `.env`, then source `.env` before running OpenTofu or deploying NixOS.

```sh
export EDGE_ACME_EMAIL="primary@example.org"
export CLOUDFLARE_DNS_API_TOKEN="replace-me"
export CLOUDFLARE_API_TOKEN="${CLOUDFLARE_DNS_API_TOKEN}"
export TF_VAR_cloudflare_api_token="${CLOUDFLARE_DNS_API_TOKEN}"
```

No permanent public `A`, `AAAA`, or `CNAME` record is required for `*.lab.example.org` as long as access stays LAN-only. AdGuard keeps resolving `*.lab.example.org` to `lab-core` internally. The ACME DNS provider will create and remove temporary TXT records under:

```text
_acme-challenge.lab.example.org
```

The certificate state is stored on `lab-core` under `/var/lib/acme/`. nginx reads the certificate through the NixOS virtual host configuration and reloads after ACME renewal.

OpenTofu can manage public Cloudflare DNS records. The checked-in example includes CAA records allowing Let's Encrypt to issue for `example.org`, `lab.example.org`, and `*.lab.example.org`; keep `enable_cloudflare_dns = false` until Cloudflare API credentials are configured. If `cloudflare_zone_id` is left empty, OpenTofu looks up the `example.org` zone by name.

The NixOS edge module requests a certificate for both `lab.example.org` and `*.lab.example.org` and wires that certificate into nginx.

Additional app hostnames should be added to the nginx virtual hosts in [nix/hosts/core/default.nix]($HOME/nix/hosts/core/default.nix:229). The wildcard DNS rewrite means any `*.lab.example.org` hostname will already resolve to `lab-core`; you only need to tell nginx which upstream each hostname should proxy to.

### Remote Access with Tailscale

This lab uses Tailscale on `lab-core` for private remote access without router port forwards or a static ISP IP. `lab-core` advertises the lab subnet route by default:

- `192.0.2.0/24` for lab services behind AdGuard and nginx

OpenTofu can manage the Tailscale admin-console pieces through the official Tailscale provider. Set a Tailscale API token outside source control:

```sh
export TF_VAR_tailscale_api_key="tskey-api-..."
export TF_VAR_tailscale_tailnet="-"
```

Then enable the tailnet-wide settings:

```hcl
enable_tailscale_management = true
```

The first OpenTofu apply will generate an auth key, enable MagicDNS, and configure split DNS for `lab.example.org`. When `enable_core_vm = true`, split DNS defaults to `core_vm_ip`; before the VM migration it defaults to the legacy AdGuard LXC. Override `tailscale_split_dns_nameserver_ip` if you need to pin it during cutover.

Store the generated key in the shared edge/core sops secret before deploying NixOS:

```sh
export TAILSCALE_AUTH_KEY="$(tofu -chdir=terraform output -raw tailscale_core_auth_key)"
```

If you prefer not to let OpenTofu generate the auth key, create one in the Tailscale admin console and export it manually:

```sh
export TAILSCALE_AUTH_KEY="tskey-auth-..."
```

The `lab-core` VM runs Tailscale natively, including IP forwarding and the advertised route.

After the first NixOS deploy, `lab-core` should be joined to the tailnet. Enable device management and apply OpenTofu again:

```hcl
enable_tailscale_core_device_management = true
```

That second apply approves the advertised subnet route and disables key expiry for the managed Tailscale device.

Once approved, remote clients connected to your tailnet should resolve `jellyfin.lab.example.org`, `movies.lab.example.org`, `downloads.lab.example.org`, and other configured lab hosts through AdGuard, then reach nginx on `lab-core` over Tailscale.

### qBittorrent

qBittorrent now runs on `lab-core` with a fresh declarative config. When the Arr stack is used, Radarr and Sonarr should point at `127.0.0.1:8080` or `downloads.lab.example.org`.

The qBittorrent NixOS module currently runs `qbittorrent-nox` on port `8080` with persisted config under `/var/lib/qbittorrent`. VPN isolation is not currently implemented in the NixOS module; add WireGuard and firewall policy there before relying on this host for VPN-bound downloads.

Remote access flows through Tailscale on `lab-core`:

```text
remote client -> Tailscale -> lab-core nginx -> qBittorrent:8080
```

The default design keeps one Tailscale ingress point and uses nginx for `downloads.lab.example.org`.

## Jellyfin Storage Model

Jellyfin now runs on `lab-core`. Its service state starts fresh; the existing external SSD media should be mounted into the VM later.

- Root filesystem is sized by `core_vm_disk_gb` on `core_vm_storage`; the default value is 96 GiB
- Media stays on the external SSD and is not copied during migration
- Mount the media path into the VM at `/srv/media` later

When no external media mount is configured, Jellyfin starts with an empty library.

Suggested pattern for an external SSD:

1. Attach or pass through the SSD to the VM.
2. Mount it at `/srv/media`.
3. Point Jellyfin, Radarr, and Sonarr at `/srv/media/movies` and `/srv/media/tv`.
