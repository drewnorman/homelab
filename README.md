# Homelab

This repo manages one consolidated NixOS VM:

- `lab-core` as a NixOS VM for reverse proxy, TLS, Tailscale, auth, monitoring, media apps, downloads, and the legacy AdGuard Home resolver
- reproducible service configuration through OpenTofu, NixOS, deploy-rs, and sops-nix
- external SSD media/download content is managed outside the VM root disk and mounted at `/srv/media` and `/srv/downloads`

The checked-in network examples use documentation addresses. The Proxmox host address is managed outside this project.

## Architecture

The control plane is intentionally split by ownership:

- OpenTofu owns Proxmox resources: the `lab-core` VM, VMID, CPU, memory, disk, network address, and provider-managed DNS or tailnet settings.
- OPNsense runs household routing, firewalling, DHCP, and local DNS. Its operational configuration and recovery exports are kept privately.
- A separate OpenTofu root owns the OpenAI project control plane; its Admin key remains operator-local and never reaches Terraform state, CI, sops, or `lab-core`.
- `terraform/youtube` enables the YouTube Data API in the personal Google Cloud project and creates a key restricted to that API.
- NixOS owns guest configuration: users, services, secrets, firewall rules, app settings, and package state.
- deploy-rs is the NixOS deployment path. Host self-upgrade is disabled by default so deploy failures have one primary control loop to inspect.

Reproducibility comes from the checked-in OpenTofu configuration, Nix flake, host metadata, service modules, and encrypted sops files. Runtime content such as media files and application databases is intentionally outside the declarative source of truth unless a service module explicitly manages it.

### Finding the lab-core configuration

Start with [default.nix](nix/hosts/core/default.nix) for the module list, host packages, Podman backend, and ordered directory rules. Modules in [nix/hosts/core/](nix/hosts/core/) keep service definitions, startup scripts, and secret declarations together. [settings.nix](nix/hosts/core/settings.nix) holds values shared across modules, including local service endpoints and the SSD device path.

| Area | Files under `nix/hosts/core/` |
| --- | --- |
| DNS, Tailscale, firewall and storage | `networking.nix`, `storage.nix` |
| LLDAP, Authelia, nginx and ACME | `identity.nix`, `ingress.nix` |
| Portal and configuration shared by Dashy and nginx | `dashy.nix`, `dashy-config.nix` |
| Metrics, alerts, Grafana, logs and network probes | `monitoring.nix`, `dashboards.nix`, `logging.nix`, `network-monitoring.nix`, `network-snmp.nix` |
| Home automation, cameras, voice and AI | `home-assistant.nix`, `mqtt.nix`, `frigate.nix`, `voice.nix`, `ai.nix` |
| Media services, plugins, subtitles and downloads | `jellyfin.nix`, `media.nix`, `bazarr.nix`, `qbittorrent.nix` |
| API provisioning across media applications | `media-integrations.nix` |

The [service memory collector](nix/modules/service-memory.nix) runs on the host. Its Grafana panels live in [dashboards.nix](nix/hosts/core/dashboards.nix).

The [service migration guide](docs/service-migration.md) covers splitting the roles across hosts. Keep the deployment-specific sequence and recovery details private.

## Prerequisites

- OpenTofu installed locally
- A Proxmox API token with permissions to create and manage the `lab-core` VM
- A NixOS cloud-init VM template in Proxmox for `lab-core`
- A local `.env` file exporting secret `TF_VAR_*` values plus `TF_VAR_ssh_public_key`
- A private `terraform/terraform.tfvars` for Proxmox and OpenTofu deployment settings
- Private `.secrets/household-network.json` and `.secrets/deployment.json` files for NixOS, plus `.secrets/gcs.tfbackend` for the state bucket
- An OpenAI Admin API key exported as `OPENAI_ADMIN_KEY` when operating `terraform/openai`

## Secrets

On a new checkout, copy the example inputs and replace their documentation values before deploying. Preserve existing private configuration when updating a deployment:

```sh
umask 077
cp -n .env.example .env
cp -n terraform/terraform.tfvars.example terraform/terraform.tfvars
install -d -m 0700 .secrets
cp -n nix/lib/household-network.example.json .secrets/household-network.json
cp -n nix/lib/deployment.example.json .secrets/deployment.json
cp -n terraform/gcs.tfbackend.example .secrets/gcs.tfbackend
"$EDITOR" terraform/terraform.tfvars .secrets/household-network.json .secrets/deployment.json .secrets/gcs.tfbackend .env
set -a
source .env
set +a
```

Keep the VM address, gateway, and legacy Tailscale routes consistent across both
private files. Use the existing split-DNS address and route approvals during the
Tailscale hold. CI evaluates NixOS with the checked-in example. Deployments use
both private JSON files. The example domain `lab.example.org` stands for your
own DNS zone throughout this guide. Match `domain` to `search_domain`, the SSH
authorized keys to the provisioning key and `externalStorageDevice` to
`core_vm_media_disk_path`. Put these settings in ignored inputs. Nix can copy
them to its store, so keep passwords and tokens in SOPS.

The `primary` and `secondary` slots map the two existing Home Assistant accounts
to their LLDAP password fields. Keep each username paired with its encrypted
password. Group `ai_users` permits access to Open WebUI and `ai_admins` selects
the admin role. Provisioning adds memberships. Revoke obsolete memberships
in LLDAP and renew sessions when reducing access.

Run `nix/secrets/setup.sh` with Python 3 and SOPS for initial bootstrap only.
It reads a trusted local `.env`, prompts for missing passwords and skips
existing files. Use `sops` from `nix/` to edit individual credentials.
`--force` requires decryption access and regenerates managed keys. It retains
existing OpenAI and Grafana keys and unrelated fields. Each
file is replaced individually, so an error can leave earlier files updated.

Provisioned guests are managed over SSH keys only. `TF_VAR_ssh_public_key` is injected during provisioning as the launch/bootstrap key, and deploy-rs uses that key to connect as `root`.

### Public source boundary

This repository is public. Keep household topology and incident timelines in
private operational notes, with a separate backup. Keep production addresses,
VLAN tags, and host mappings in the ignored deployment inputs. `notes/` is ignored for
local working copies; it is not a backup. The Home Assistant household
automation and dashboard assets are deployed from SOPS-encrypted files under
`nix/secrets/`, so edits must be encrypted before they are committed. Do not
add plaintext exports, saved OpenTofu plans or state, or credential values to
Git. Public SSH keys and age recipients are identifiers, not private keys.

Stage the intended files and run `just check-privacy` before building. The
[scanner](scripts/check-privacy.py) reads the index and tracked working files
independently. Untracked files are outside its scope. Run `just test-privacy`
for the synthetic tests. The tools use the locked Nixpkgs input.

Once committed, verify your upstream reference and run `just check-publish`
for `origin/master..HEAD`, or pass another verified ancestor. Use
`just check-publish full` for every commit reachable from HEAD. Publication
checks require a clean tracked checkout and full history. They inspect commit
identities, messages and intermediate files. No command pushes or fetches Git refs.

Both checks run Gitleaks and look for private identifiers, password hashes,
image metadata, unexpected secret files and SOPS recipient mismatches. They
suppress matched lines and never decrypt credentials. Review filenames,
topology, roles, images and nonstandard inputs separately. A passing check
does not cover other branches, tags or GitHub pull request references.

## Usage

Set `LAB_CORE_HOST` and `PROXMOX_SSH_HOST` from your private inputs when
using the SSH examples below.

Update `terraform/terraform.tfvars` for your node name, storage names, template VMID, and static IP. The default layout puts `lab-core` on the Trusted VLAN:

```hcl
enable_core_vm         = true
core_vm_template_vm_id = 9000
core_vm_ip             = "192.0.2.10"
```

OpenTofu verifies the Proxmox API certificate. The current node uses its
cluster CA and a certificate whose subject alternative names include the
Proxmox host IP. Copy the **public CA certificate** from
`/etc/pve/pve-root-ca.pem` over authenticated SSH to an ignored local file
such as `.secrets/proxmox-ca.pem`, then set `SSL_CERT_FILE` to its absolute path
in `.env`. Set `PROXMOX_API_URL` to the endpoint from your private tfvars and verify the certificate before running OpenTofu:

```sh
curl --cacert "$SSL_CERT_FILE" "$PROXMOX_API_URL"
```

Then run:

```sh
tofu -chdir=terraform init -backend-config=../.secrets/gcs.tfbackend
tofu -chdir=terraform fmt
tofu -chdir=terraform validate
tofu -chdir=terraform plan
tofu -chdir=terraform apply
```

The OpenAI project has an isolated root and state prefix. Its staged rollout,
dashboard-only billing prerequisites, key bootstrap, and negative tests are
documented in private operational notes:

```sh
cp -n terraform/openai/terraform.tfvars.example terraform/openai/terraform.tfvars
export OPENAI_ADMIN_KEY='...'
"$EDITOR" terraform/openai/terraform.tfvars
tofu -chdir=terraform/openai init -backend-config=../../.secrets/gcs.tfbackend
tofu -chdir=terraform/openai plan -out=tfplan-openai
tofu -chdir=terraform/openai apply tfplan-openai
scripts/bootstrap-openai-key.sh
```

Do not commit `terraform/openai/terraform.tfvars`, a saved plan, or any OpenAI
key. The project and service account use `prevent_destroy`; removing either
guard requires an intentional configuration change and a dedicated plan.

The YouTube root needs its own private project ID. Copy
`terraform/youtube/terraform.tfvars.example` to `terraform/youtube/terraform.tfvars`
and set `project_id`. Initialize from the repository root with
`tofu -chdir=terraform/youtube init -backend-config=../../.secrets/gcs.tfbackend`.
All three roots share the bucket input and retain separate state prefixes.
When updating an existing checkout, keep the original bucket, project and
notification address. Stop if initialization proposes migrating state.
Ignored `*.auto.tfvars` files can supply individual settings without editing
an existing `terraform.tfvars`. Back up all private inputs outside Git.

After OpenTofu provisions `lab-core`, deploy the consolidated NixOS host:

```sh
cd nix
nix run .#deploy-core
```

The deploy apps read `../.secrets/household-network.json` from the `nix/`
directory and require `deployment.json` alongside it. Set `HOMELAB_NETWORK_CONFIG` to an alternate network file if needed. The LAN
target uses the static VM address from that file. Do not upload private
deployment builds to a public binary cache. The deploy-rs CLI and its Nix 2.30 runtime
come from the flake-locked nixpkgs binary cache; the compatible runtime avoids
the deploy-rs failure with Nix 2.33 and newer. The deploy-rs input remains the
source of activation helpers and deployment checks.

GitHub Actions runs CI on pull requests to `master` and on pushes to `master`.
CI checks tracked content and runs the privacy tests, checks the Nix flake, builds the `core` system closure, and validates the
OpenTofu configuration without touching remote state. CI also requires
Conventional Commit subjects for pushed or pull-request commits. To enable the
same check locally, run:

```sh
git config core.hooksPath .githooks
```

Deploys stay manual from a trusted machine over SSH/Tailscale with deploy-rs.

Recommended GitHub protection for this homelab is intentionally small: protect
`master`, require pull requests before merging, require the `nix` and
`opentofu` checks, require branches to be up to date before merge, and
allow administrators to bypass only for emergency break-glass fixes.

If Nix is not installed locally, run deploys through Podman with a persistent
Nix store volume. Create the volume once:

```sh
podman volume create homelab-nix-store
```

Then run deploys from the repo root:

```sh
podman run --rm \
  -e 'NIX_CONFIG=experimental-features = nix-command flakes' \
  -v homelab-nix-store:/nix \
  -v "$PWD":/workspace \
  -v "$HOME/.ssh":/root/.ssh:ro \
  -w /workspace/nix \
  docker.io/nixos/nix:latest \
  nix run .#deploy-core -- --skip-checks --ssh-opts '-i /root/.ssh/id_ed25519 -F /dev/null'
```

The named volume keeps downloaded Nix paths between runs, avoiding the cold
store rebuild behavior of one-shot containers.

If stale provider-managed resources from optional Cloudflare or Tailscale management remain in state while those integrations are disabled, remove those stale state entries or re-enable the matching credentials before expecting a full clean plan.

Jellyfin and the Arr stack store media on an external SSD. [OpenTofu](terraform/core-vm.tf) attaches the external partition to `core_vm_id` with a root-only Proxmox `qm set` provisioner. [NixOS](nix/hosts/core/storage.nix) mounts it by filesystem UUID and sets up the media and download bind mounts.

### VM Template Assumptions

The `core` NixOS host defaults are recorded in [nix/lib/hosts.nix](nix/lib/hosts.nix):

- network interface: `ens18`
- boot device: `/dev/vda`
- root filesystem: `/dev/disk/by-label/nixos`
- root filesystem type: `ext4`

If the Proxmox template uses different names, update those host metadata fields before deploying `.#core`.

## Service Layout

`lab-core` runs these roles on one NixOS VM:

- AdGuard Home for the legacy Tailscale DNS path
- nginx and ACME for local HTTPS
- Tailscale for remote private access
- Authelia and LLDAP for auth
- Dashy for the LAN service portal
- Grafana, Prometheus, Alertmanager, blackbox exporter, and node exporter for monitoring
- Home Assistant for house automation, device integrations, and local Assist voice services
- Frigate for local camera live views and short object-triggered recordings
- Open WebUI for the curated OpenAI-backed household chat service
- Jellyfin, Jellyseerr, Radarr, Sonarr, Prowlarr, Bazarr, and qBittorrent

For local-only HTTPS:

- OPNsense Unbound resolves `lab.example.org` and `*.lab.example.org` to `lab-core` for household clients
- nginx in `lab-core` serves `*.lab.example.org` with a public Let's Encrypt wildcard certificate
- only hosts explicitly listed in the nginx virtual host config are proxied
- nothing needs to be exposed on your router

Friendly service names are preferred for day-to-day use:

- `lab.example.org` for the service portal
- `dns.lab.example.org` for AdGuard Home
- `grafana.lab.example.org` or `status.lab.example.org` for Grafana
- `logs.lab.example.org` for live service logs in Grafana Explore
- `prometheus.lab.example.org` for Prometheus
- `alerts.lab.example.org` for Alertmanager
- `house.lab.example.org` for Home Assistant
- `cams.lab.example.org` for Frigate cameras
- `ai.lab.example.org` for Homelab AI
- `watch.lab.example.org` for Jellyfin
- `catalog.lab.example.org` for Jellyseerr
- `movies.lab.example.org` for Radarr
- `tv.lab.example.org` for Sonarr
- `indexers.lab.example.org` for Prowlarr
- `subtitles.lab.example.org` for Bazarr
- `torrents.lab.example.org` for qBittorrent

The app-native names such as `adguard.lab.example.org`, `jellyfin.lab.example.org`, `jellyseerr.lab.example.org`, `radarr.lab.example.org`, `sonarr.lab.example.org`, `prowlarr.lab.example.org`, `bazarr.lab.example.org`, and `qbittorrent.lab.example.org` remain valid aliases.
`assistant.lab.example.org` redirects to the canonical Home Assistant URL.
Both names currently use the Authelia gate.

### Gmail in Homelab AI

The Gmail connector uses Google's Gmail MCP server to search and read threads
with each user's own Google authorization. Connect once in **+ → Tools → Gmail**,
then ask about your email in any chat. **Disconnect OAuth** in the same menu
stops future Gmail access. Excerpts used to answer a question go to OpenAI and
can remain in saved chats after disconnecting.

To enable the connector, set up a Google Cloud project with the Gmail API and
Gmail MCP API. Create a multi-user OAuth web client, select **Use this client
for an AI-powered agent**, and request only `gmail.readonly`. Register
`https://ai.lab.example.org/oauth/clients/mcp:gmail/callback` as the authorized
redirect URI. For a pilot with personal Gmail accounts, add those accounts as
External test users. Google expires External Testing refresh tokens after seven
days. See [Google's Gmail MCP setup](https://developers.google.com/workspace/gmail/api/guides/configure-mcp-server)
and [Google's refresh token limits](https://developers.google.com/identity/protocols/oauth2/#expiration).

From `nix/`, create `secrets/open-webui-gmail.yaml` with `sops` and add these
keys in the editor. Include only the encrypted file in the deployment checkout.
The connector is disabled when the file is absent.

```yaml
gmail-mcp-client-id: "Google OAuth web client ID"
gmail-mcp-client-secret: "Google OAuth web client secret"
```

Back up `/var/lib/open-webui` with the service stopped before upgrading Open
WebUI, and retain the existing `open-webui-secret-key`. The upgrade can migrate
the database. If it needs to be rolled back, stop the service and restore the
pre-upgrade backup before starting the previous image. After deployment, connect
two Homelab AI users to separate mailboxes and verify that each can find only
their own test messages. Check ordinary web research and disconnect one user
to confirm the other user's Gmail access still works.

### Household network

OPNsense routes and filters traffic between the Management, Trusted, IoT, and
Guest VLANs. Dnsmasq on OPNsense serves IPv4 DHCP. Unbound is the primary
household resolver and handles local service names and DNS filtering. OPNsense
also supplies a separate Dnsmasq DNS listener for the two devices whose
restricted cloud rules depend on it.

Keep one DHCP server active per network during a handoff. Verify fresh leases
and local and public DNS lookups from a client. The
[public incident summary](docs/netgear-dns-incident-2026-11-06.md) records the
recovery lessons. Keep exact reservations, device-specific firewall rules,
configuration exports, and rollback commands in private operational notes.

### Cameras

Frigate runs on `lab-core` at `https://cams.lab.example.org`, behind the existing
Authelia `homelab_admins` policy. nginx terminates HTTPS and proxies to
Frigate's HTTP web port, which is mapped only to `127.0.0.1`. Frigate's
unauthenticated API and RTSP/WebRTC ports are not exposed on the LAN. Remote
browser access to the migrated service remains part of the staged Tailscale
validation.

Frigate's camera and retention template lives in `nix/assets/frigate/config.yml`.
NixOS fills in the broker and camera addresses from the private network JSON.
The service installs the rendered file to `/var/lib/frigate/config/config.yml` on every
start, so UI changes to the Frigate config are replaced on the next restart.
Change the tracked YAML and deploy NixOS instead. Camera credentials live in
the sops-encrypted `nix/secrets/frigate.yaml` and enter the Podman container
through a root-only environment file. Do not put credentials in the tracked
Frigate YAML.

The cameras use stable LAN addresses from the private network JSON.
Their DHCP reservations, radio identifiers, and router settings are kept in
private operational notes. Administrator credentials are encrypted separately
from the RTSP accounts Frigate needs. The [public RTSP trial summary](docs/thingino-rtsp-stability-2026-10-31.md)
records the diagnostic approach without device-level measurements.

Set `frigate.panV2` in `.secrets/household-network.json` to the Pan v2's
verified DHCP reservation before deploying. The Pan v2 uses the same two H.264
streams as the v3 cameras, with manual pan and tilt through Frigate's ONVIF
controls. Use URL-safe characters for its RTSP/ONVIF account so go2rtc and
ONVIF can use the same credentials.

After flashing each Thingino Wyze v3 camera:

1. Give it a stable address using the active DHCP service or a static camera
   configuration, and confirm its main and lower resolution RTSP streams in
   Thingino. Set both streams to H.264 if available, with the lower resolution
   stream at 5 fps. Set the main/substream bitrates to 2,500/500 kb/s and keep
   the main stream at 25 fps.
2. From `nix/`, make `ssh-to-age` available (`nix shell nixpkgs#ssh-to-age`)
   and edit the encrypted secret with:

   ```sh
   SOPS_AGE_KEY_CMD="ssh-to-age -private-key -i $HOME/.ssh/id_ed25519" sops secrets/frigate.yaml
   ```

   The operator age recipient was derived from that SSH key, but plain
   `sops secrets/frigate.yaml` cannot use the SSH private key directly to
   decrypt an `age1...` recipient. This command derives the age identity when
   needed without saving a second private key. Replace the camera's
   `REPLACE_ME` values with the account shown under Thingino's **Settings →
   RTSP/ONVIF Access**. The camera's `root` login is not the RTSP account.
   URL-encode any reserved characters in those values because go2rtc reads
   them inside RTSP URLs. Keep them on one line. The file is encrypted when
   saved.
3. Change that camera's `enabled` value to `true` in
   `nix/assets/frigate/config.yml`, then deploy NixOS with `nix run .#deploy-core`
   from the `nix/` directory. The main stream is assigned to recording and
   live viewing, and the lower resolution stream to detection. Use the same
   aspect ratio for both streams where possible.
4. Confirm that the camera appears in Live and that a person, vehicle, cat,
   dog, or bird produces a playable Review item. Ordinary motion without a
   recognized object should not leave a recording.

The default object list is `person`, `car` (including Frigate's default truck
mapping), `motorcycle`, `bicycle`, `bus`, `dog`, `cat`, and `bird`. Continuous and
general motion retention are disabled. Alert and detection clips, including
five seconds before and after each event, are retained for a rolling three
days. Frigate stores media at `/srv/storage/external/cameras/frigate` and will
not start if the external SSD is not mounted. Its configuration and database
stay under `/var/lib/frigate/config` on the VM disk. Exported clips are not
removed by the three-day retention policy.

Check the service and resource use after all cameras are active:

```sh
ssh "root@$LAB_CORE_HOST" 'systemctl status podman-frigate --no-pager; podman stats --no-stream frigate'
ssh "root@$LAB_CORE_HOST" 'mountpoint /srv/storage/external; df -h /srv/storage/external'
```

If detection falls behind or the shared VM becomes busy, reduce the camera
substream resolution or move Frigate to hardware with an accelerator. The
service's live view uses Frigate's bundled go2rtc; no separate restreaming
service is required.

#### Home Assistant camera integration

`lab-core` runs an authenticated Mosquitto broker on TCP port `1883` for
Home Assistant, Frigate, and the Thingino cameras. Each client has its own
password in `nix/secrets/mqtt.yaml`. The broker has no nginx route. Frigate's
MQTT settings are tracked in `nix/assets/frigate/config.yml`; its RTSP restream
is mapped only to host loopback on port 8554 for Home Assistant live views.
Home Assistant includes the Frigate custom component from Nixpkgs.

The live Home Assistant instance has both the MQTT and Frigate integrations
configured. On a fresh Home Assistant data directory, recreate them as follows:

1. In Home Assistant, add **Settings → Devices & services → Add integration →
   MQTT**. Use the lab-core address, port `1883`, username `homeassistant`, and the
   matching password from `nix/secrets/mqtt.yaml`. The [Frigate integration
   guide](https://docs.frigate.video/integrations/home-assistant/) requires this
   shared broker.
2. On each Thingino camera, set `ha.mqtt.host` to the lab-core address and
   `ha.mqtt.username` and `ha.mqtt.password` to that camera's dedicated MQTT
   account in `/etc/thingino.json`. Set `ha.enabled` to `true` and
   `ha.enable_live_view`, `ha.enable_ota`, and `ha.enable_reboot` to `false`,
   then restart `/etc/init.d/S93ha`. Frigate supplies live video. The [Thingino
   guide](https://github.com/themactep/thingino-firmware/blob/master/docs/homeassistant.md)
   describes the discovery entities and commands.
3. In Home Assistant, add the **Frigate** integration with
   `http://127.0.0.1:8971` as its URL. Its packaged component is installed by
   NixOS, so HACS is not required. Confirm all cameras show live video, object
   events, and recordings. Thingino's discovered devices provide motion and
   hardware controls.

Keep `nix/secrets/mqtt.yaml` encrypted when editing credentials. If a password
changes, redeploy NixOS and update the matching Home Assistant or Thingino
client. The Frigate integration uses its own MQTT account automatically.

#### Household dashboard and phone alerts

Home Assistant loads its UI-managed automations and a separate Nix-managed
household dashboard and alert configuration. The latter are stored as encrypted
binary SOPS files in `nix/secrets/household-automations.enc` and
`nix/secrets/household-status.enc`; the core VM decrypts them at activation.
Keep plaintext edits in private working files and re-encrypt before committing.
The default Overview dashboard remains UI-managed. Device names, presence
rules, notification targets, and recovery details are documented privately.

The TV status integration uses a forced-command SSH key that cannot open a
shell or forward connections. Its private key is encrypted in
`nix/secrets/cat-tv-status.yaml`; the corresponding public key and pinned host
key are tracked under `nix/assets/homeassistant/`. The YouTube Data API key is
created by the isolated OpenTofu root, restricted to that API, and encrypted
into `nix/secrets/youtube.yaml` for Home Assistant.

### Monitoring

In the single VM layout, `lab-core` runs Grafana, Loki, Grafana Alloy, Prometheus, Alertmanager, blackbox exporter, and node exporter locally.

Dashy is the default portal at `https://lab.example.org`. nginx guards the portal with Authelia and forwards the authenticated user to Dashy so the dashboard can hide sections by user. Grafana remains available at `https://grafana.lab.example.org` and `https://status.lab.example.org`. Prometheus and Alertmanager are proxied through nginx at `https://prometheus.lab.example.org` and `https://alerts.lab.example.org`; these routes use the same Authelia forward-auth guard as the other internal admin tools.

The provisioned Grafana dashboards cover homelab overview, host health, service health, and storage/media state. Prometheus checks node exporter, failed systemd units, key filesystem usage, read-only filesystems, public service endpoints, response latency, and TLS expiry.

On **Host Health**, compare **Memory Pressure (Full Stalls)** with the two
service memory charts. The first adds anonymous memory and shared memory
(including tmpfs). The second shows the full cgroup charge including file
cache and kernel memory. The FFmpeg line estimates anonymous RSS across
Frigate's FFmpeg processes and overlaps the Frigate total. Do not add it
to the service totals.

The unprivileged `homelab-memory.timer` samples every 30 seconds. The
existing node exporter reads `/run/prometheus-node-exporter/memory.prom`. Service
names stay stable across Podman restarts. Stopped services drop out at the
next sample. To check for stale data, query
`time() - node_textfile_mtime_seconds{file="/run/prometheus-node-exporter/memory.prom"}`
in Prometheus and inspect `journalctl -u homelab-memory` if the sample
is more than two minutes old.

Open **Network Overview** from Homelab Overview for the gateway, switch, and AP
dashboards. The wired checks from `lab-core` measure the gateway's TCP DNS
listener, two public IPv4 targets, and local and public DNS answers. The
internet probe charts use the `lab-core` vantage point. OPNsense Reporting →
Health shows the gateway's own monitoring results.

Bring up network telemetry in this order:

1. Install `os-node_exporter` on OPNsense. Bind it to the Trusted gateway
   address on TCP 9100, enable CPU, memory, and network collectors, and allow
   only `lab-core` to reach it. Verify `/metrics` from `lab-core`, then set
   `networkMonitoring.gatewayExporter` in the private household JSON. Use
   `gatewayInterfaces` to select the actual WAN and VLAN interface names and
   `gatewayUi` for the System Health link.
2. Set each device's private `address` for its reachability probe. Allow ICMP
   echo from `lab-core` to those addresses. For devices that support read-only
   SNMPv3, configure SHA authentication and AES privacy using the separate
   device credentials in `nix/secrets/network-snmp.enc`. Allow UDP 161 from
   `lab-core` to SNMP-enabled devices only. Verify that the devices can route
   replies to `lab-core`. A switch without a return route can use a host
   route through the Management gateway. Enable each device's `snmp` field
   once a direct authenticated check from `lab-core` succeeds. Use the observed
   SNMP interface names for switch `portLabels`, switch `apPort`, and the
   optional AP `uplink` selector. If the AP lacks the required SNMPv3 support,
   use its reachability probe and switch-side uplink counters.
3. Verify the scrapes in Prometheus and confirm each instrumented uplink's rate
   changes with traffic. Set `networkMonitoring.alerts` after 24 hours of
   healthy connectivity measurements to enable five-minute DNS and Internet
   failure warnings through Alertmanager. All probes and notifications depend
   on `lab-core` being up.

Grafana also has a Loki datasource fed by Grafana Alloy from the `lab-core` systemd journal. Use `https://logs.lab.example.org/explore` for a live, filterable log stream. Useful LogQL starting points are `{job="systemd-journal"}`, `{unit="nginx.service"}`, `{unit="qbittorrent.service"}`, and `{level="err"}`.

For gateway logs, select Loki and query `{job="opnsense"}`. Add `syslog_identifier="filterlog"` for firewall events or `syslog_identifier="dnsmasq-dhcp"` for DHCP. OPNsense sends RFC 5424 syslog over TCP port 1514. The Alloy listener binds to the `lab-core` LAN address, and the host firewall accepts connections from the gateway's LAN address only. Local gateway logging remains available during a collector outage.

The NetFlow pilot exports NetFlow v9 from the Trusted VLAN to `lab-core` on UDP port 2055. The collector accepts flows from the gateway's LAN address and retains up to seven days or 1 GiB. With `trusted_cidr` set to the Trusted subnet, use these reports as root on `lab-core` to rank cross-subnet downloads and uploads by bytes:

```sh
nfdump -R /var/lib/netflow -s dstip/bytes -n 10 "dst net $trusted_cidr and not src net $trusted_cidr"
nfdump -R /var/lib/netflow -s srcip/bytes -n 10 "src net $trusted_cidr and not dst net $trusted_cidr"
```

### Home Assistant Voice

Home Assistant runs at `https://house.lab.example.org` with its native login;
`assistant.lab.example.org` redirects there. Access is limited to LAN and Tailscale
clients, and this route does not use the Authelia gate. Local Assist services
run on `lab-core` through Wyoming:

- faster-whisper on `127.0.0.1:10300` for speech-to-text
- Piper on `127.0.0.1:10200` for text-to-speech, using `en_US-joe-medium`
- openWakeWord on `127.0.0.1:10400` for VM-hosted wake-word detection

For the first room microphone, pass a dedicated USB mic or USB speakerphone
through from the Proxmox host to VM `120`. `lab-core` runs a local Wyoming
satellite named `House USB Mic` on `127.0.0.1:10700`. It is gated on an ALSA
capture device, so the service stays inactive until the USB mic is visible
inside the VM.

After plugging the mic into the Proxmox host, identify its USB vendor/product
ID:

```sh
ssh "root@$PROXMOX_SSH_HOST" 'lsusb'
```

Pass it through to `lab-core`, replacing `vvvv:pppp` with the USB ID:

```sh
ssh "root@$PROXMOX_SSH_HOST" 'qm set 120 -usb0 host=vvvv:pppp,usb3=1'
```

Then verify the VM sees an ALSA capture device:

```sh
ssh "root@$LAB_CORE_HOST" 'lsusb; arecord -l; systemctl status wyoming-satellite --no-pager'
```

If the satellite does not start automatically after hotplug, start it once:

```sh
ssh "root@$LAB_CORE_HOST" 'systemctl start wyoming-satellite'
```

The custom wake word is intended to be `Hey Rudy`. Train an openWakeWord model
for that phrase with the upstream openWakeWord training notebook, place the
resulting `.tflite` file under
`/var/lib/wyoming/openwakeword/custom/` on `lab-core`, then add these Wyoming
services in Home Assistant:

- satellite: `tcp://127.0.0.1:10700`
- openWakeWord: `tcp://127.0.0.1:10400`
- faster-whisper: `tcp://127.0.0.1:10300`
- Piper: `tcp://127.0.0.1:10200`

Wake-word detection runs on `lab-core`; the USB mic only provides capture
audio to the VM.

Alertmanager sends warning and critical alerts to Slack through an incoming webhook. Create a dedicated free Slack workspace and a `#homelab-alerts` channel, then set the webhook URL in `.env` before running `nix/secrets/setup.sh`:

```sh
export SLACK_WEBHOOK_URL="https://hooks.slack.com/services/..."
```

The webhook is stored as the `slack-webhook-url` key in `nix/secrets/edge.yaml`; do not commit the raw URL. Informational alerts remain visible in Prometheus/Alertmanager/Grafana without Slack notifications.

The wildcard certificate is issued with DNS-01 validation through Cloudflare using NixOS `security.acme`. DNS-01 proves ownership by creating temporary `_acme-challenge.lab.example.org` TXT records, so ports 80 and 443 do not need to be exposed publicly.

### Browser-Trusted HTTPS

The domain `example.org` is hosted on Cloudflare DNS. In the single VM layout, `lab-core` issues and renews the trusted certificate with Cloudflare's API.

1. In Cloudflare, create an API token with Zone:Read and DNS:Edit for `example.org`.
2. Set `acmeEmail` in `.secrets/deployment.json`. Set `CLOUDFLARE_DNS_API_TOKEN`, `CLOUDFLARE_API_TOKEN`, and the matching `TF_VAR_...` export in `.env`, then source `.env` before running OpenTofu or deploying NixOS.

```sh
export CLOUDFLARE_DNS_API_TOKEN="replace-me"
export CLOUDFLARE_API_TOKEN="${CLOUDFLARE_DNS_API_TOKEN}"
export TF_VAR_cloudflare_api_token="${CLOUDFLARE_DNS_API_TOKEN}"
```

Keep `*.lab.example.org` in internal DNS. OPNsense Unbound resolves the lab names
to `lab-core` for household clients. The ACME DNS provider creates and removes
temporary public TXT records under:

```text
_acme-challenge.lab.example.org
```

The certificate state is stored on `lab-core` under `/var/lib/acme/`. nginx reads the certificate through the NixOS virtual host configuration and reloads after ACME renewal.

OpenTofu can manage public Cloudflare DNS records. The checked-in example includes CAA records allowing Let's Encrypt to issue for `example.org`, `lab.example.org`, and `*.lab.example.org`; keep `enable_cloudflare_dns = false` until Cloudflare API credentials are configured. If `cloudflare_zone_id` is left empty, OpenTofu looks up the `example.org` zone by name.

The NixOS core module requests a certificate for both `lab.example.org` and `*.lab.example.org` and wires that certificate into nginx.

Add new app hostnames to the nginx virtual hosts in [ingress.nix](nix/hosts/core/ingress.nix). The wildcard DNS rewrite already resolves `*.lab.example.org` to `lab-core`. Choose the upstream and authentication policy for each new virtual host.

Home Assistant voice services expect the Proxmox VM CPU type to expose the host
instruction set. Keep `core_vm_cpu_type = "host"` unless the replacement CPU
model is known to expose AVX-compatible features required by openWakeWord.

### Remote Access with Tailscale

OPNsense is the staged Tailscale subnet router for Management and Trusted.
Gateway route approval is on hold pending the packaged Disable SNAT fix and
verification that forwarded traffic preserves the client source address and
matches the assigned interface's firewall rules. Keep the current tailnet
policy, split-DNS target, legacy `lab-core` advertisement and route approval,
and lab-core key-expiry management in place during the hold. Keep AdGuard Home
running through the transition.

Review gateway route approvals, policy publication, split-DNS migration, and
legacy route retirement separately. Use the private cutover runbook for the
sequence and cellular tests with admin and family identities before retiring
the legacy path. Remote access to the migrated lab services still needs that
end-to-end check.

OpenTofu can manage the Tailscale admin-console pieces through the official Tailscale provider. Set a Tailscale API token outside source control:

```sh
export TF_VAR_tailscale_api_key="tskey-api-..."
export TF_VAR_tailscale_tailnet="-"
```

Then enable the tailnet-wide settings:

```hcl
enable_tailscale_management = true
```

With management enabled, OpenTofu manages an auth key, MagicDNS, and split DNS
for `lab.example.org`. Set `tailscale_split_dns_nameserver_ip` to the current
resolver and `tailscale_core_routes` to the currently approved routes in the
private tfvars. Preserve those values through the hold.

Store the generated key in the shared edge/core sops secret before deploying NixOS:

```sh
export TAILSCALE_AUTH_KEY="$(tofu -chdir=terraform output -raw tailscale_core_auth_key)"
```

If you prefer not to let OpenTofu generate the auth key, create one in the Tailscale admin console and export it manually:

```sh
export TAILSCALE_AUTH_KEY="tskey-auth-..."
```

The `lab-core` VM runs Tailscale natively, including IP forwarding and the advertised route.

For an enrolled `lab-core` device whose legacy route and key expiry are already
managed by OpenTofu, retain the existing device management setting:

```hcl
enable_tailscale_core_device_management = true
```

Review the plan for any changes to the legacy route, split DNS, or lab-core
device key before applying VM changes during the hold. Inspect the local
advertisement and listeners over the LAN:

```sh
ssh "root@$LAB_CORE_HOST" 'tailscale status; tailscale debug prefs'
ssh "root@$LAB_CORE_HOST" 'sysctl net.ipv4.ip_forward; ss -lntup | grep -E ":(53|80|443)[[:space:]]"'
```

### qBittorrent

qBittorrent runs on `lab-core` with declarative service config. When the Arr stack is used, Radarr and Sonarr should point at `127.0.0.1:8080` or `torrents.lab.example.org`.

The qBittorrent NixOS module runs `qbittorrent-nox` on port `8080` with persisted config under `/var/lib/qbittorrent`. VPN isolation is not implemented in the NixOS module; add WireGuard and firewall policy there before relying on this host for VPN-bound downloads.

Clients use nginx for `torrents.lab.example.org`. That vhost is protected by
Authelia for members of the `media` LLDAP group. qBittorrent
itself binds the Web UI to `127.0.0.1` and bypasses its native Web UI login for loopback
requests, so users authenticate once through Authelia while nginx and local Arr services can
reach the qBittorrent API without a second app-specific login.

### Media requests

Use [Seerr](https://catalog.lab.example.org) to request a movie or select the
seasons you want. In Seerr's **Users** settings, grant **Auto-Approve Movies**
and **Auto-Approve Series** to household requesters individually. Seerr then adds
the title immediately and shows when it becomes available in Jellyfin.

Open the title's Radarr or Sonarr link from Seerr and use **Interactive Search**.
The media stack bootstrap disables search on approval and configures the
Prowlarr sync profiles and Arr indexers for interactive search only. This also
disables RSS grabs for existing monitored titles. The selected torrent still
goes to qBittorrent and imports normally.

- **Household Movies 1080p** is Seerr's movie default. Choose a 1080p WEB-DL
  or Blu-ray encode first, with 720p or SD available for older titles. H.264
  with AAC is a starting point for broad playback compatibility.
- **Household Movies 4K** is a per-movie choice in Radarr. Compare the size of
  2160p HEVC encodes and check Jellyfin **Playback Info** on the devices that
  will play them. HDR and Dolby Vision support depends on the client.
- **Household TV Season Packs** is Seerr's TV default. Search from the season
  row for a complete 720p pack or an SD fallback. Verify the episode coverage
  and total size before grabbing. A complete 1080p pack can be selected as a
  manual exception. Leave a season waiting when the results only offer
  individual episodes or partial packs.

For each grab, compare the tracker, release group, and seeders as well as the
reported source and size. Profile rejection reasons are visible during
interactive search. The three household profiles have upgrades disabled.

## Jellyfin Storage Model

Jellyfin runs on `lab-core`. Its service data lives under the VM root disk, while media content is supplied by the external SSD mount.

- Root filesystem is sized by `core_vm_disk_gb` on `core_vm_storage`; the default value is 96 GiB
- Media stays on the external SSD
- The SSD filesystem is mounted at `/srv/storage/external`
- `/srv/storage/external/media` is bind-mounted to `/srv/media`
- `/srv/storage/external/downloads` is bind-mounted to `/srv/downloads`

Use the same stable `/dev/disk/by-uuid/` path for both Proxmox and NixOS.

If the SSD is replaced:

1. Attach or pass through the SSD to the VM.
2. Confirm the stable device path with `ls -l /dev/disk/by-label /dev/disk/by-uuid`.
3. Update `externalStorageDevice` in `.secrets/deployment.json` and `core_vm_media_disk_path` in private OpenTofu inputs. The NixOS mount and Frigate's pre-start UUID check both use this path.
4. Deploy `.#core`.
5. Point Jellyfin, Radarr, and Sonarr at `/srv/media/movies` and `/srv/media/tv`.


## Optional Proxmox helpers

The `scripts/proxmox-*` units and scripts are standalone examples for laptop
console blanking and detached bridge uplinks. Install matching Python scripts
under `/usr/local/libexec`. The recovery unit reads a root-owned
`/etc/proxmox-uplink-recovery.env` containing `UPLINK`, `BRIDGE` and
`TAGGED_VLANS` (a quoted space-separated list). Verify those values against
the host configuration before enabling the timer. Existing installed units
are independent of this checkout.
