# Provisioning and deployment

OpenTofu manages the Proxmox VM. The [Nix flake](../nix/flake.nix) builds
its operating system and deploy-rs activates it over SSH. For a guest-only
change, [check the build](#check-a-change) and [deploy lab-core](#deploy-lab-core).
Host self-upgrade is disabled.

Run commands from the repository root unless a step specifies another
directory. Prepare the [private inputs](private-inputs.md) first for any
operation against the lab.

## Check a change

Use a full Git checkout on x86_64 Linux with Bash, Just, Nix (flakes and
nix-command enabled), jq, flock and OpenTofu. Run `just install-hooks` once per
checkout. Recipes do not load `.env`. Stage new files so the Git-based flake,
formatter, linters and privacy scanner include them.

| Command | What it checks or changes |
| --- | --- |
| `just check` | Privacy, regression tests, formatting, linting, flake checks and all three OpenTofu roots |
| `just fmt` / `just check-fmt` | Format or check tracked Nix and OpenTofu sources, leaving private variable files alone |
| `just lint-nix` | Run Statix and deadnix on tracked Nix files, including tools under `scripts/` |
| `just lint` | Run `lint-nix`, `lint-shell` (ShellCheck) and `lint-python` (Ruff) without editing files |
| `just check-guest` | Run the privacy, operator, Nix formatting, lint and flake checks shared with CI |
| `just check-nix` | Evaluate the flake and explicitly build every declared guest check |
| `just check-tofu` | Initialize locked providers in temporary data directories with backends disabled, then validate each root |
| `just test-build` | Build the public guest system without activating it or leaving a result link |
| `just preflight` | [Review outgoing history](private-inputs.md#before-publication), run `check` and build the guest |

Checks use public examples. Provider installation and Nix builds may need
network access. With no existing OpenTofu CLI configuration or cache override,
validation caches providers under `$XDG_CACHE_HOME/homelab/providers`
(default `~/.cache/homelab/providers`). Backend data stays temporary.

[CI](../.github/workflows/ci.yml) checks author and committer noreply addresses,
commit subjects, the checked-out files, regression tests, formatting, linting, the
guest build and OpenTofu. Each push to `master` gets its own run. Manual
runs check commits relative to `origin/master` on feature branches. On
`master` they check the latest update since the first parent, including
merged commits. Run publication checks locally before sharing a branch.

### Update guest inputs

Start with a clean, tracked `nix/flake.lock`. Run `just update-system` to
update only `nixpkgs`, or name root inputs such as
`just update-system deploy-rs sops-nix`. The recipe builds the current public
guest, generates a temporary candidate lockfile, runs all flake checks and
compares the original and candidate guest closures. It installs the candidate
only after validation succeeds and the tracked lockfile is still clean and
unchanged. Failures leave the original file and any concurrent edits alone.
Review
`git diff -- nix/flake.lock` and the package changes before committing.
Updating inputs never deploys to the VM.

## OpenTofu state

Use OpenTofu with access to the existing GCS bucket. The [VM](../terraform/),
[OpenAI](ai.md#openai-project) and [YouTube](home-assistant.md#tv-status-and-youtube)
roots use separate state prefixes in that bucket. Initialize each root
separately. Preserve existing private values, including any overrides in
`*.auto.tfvars`. **Stop if initialization proposes a state migration.**

## Provision the VM

Use a Proxmox API token with VM management permissions, root SSH access
to Proxmox for the [SSD attachment](media.md#external-storage) and a NixOS
cloud-init template. Set the node, template VMID, storage, bridge, Trusted
VLAN and static address in `terraform/terraform.tfvars`. The
[host registry](../nix/lib/hosts.nix) expects `ens18`, boot device `/dev/vda`
and an ext4 root at `/dev/disk/by-label/nixos`. Adjust it if the template
differs.

Copy the public cluster CA from `/etc/pve/pve-root-ca.pem` over authenticated
SSH into `.secrets/proxmox-ca.pem`. Set `SSL_CERT_FILE` in `.env` to its
absolute path and reload the environment. Set `PROXMOX_API_URL` to the
`proxmox_api_url` in your private inputs. Verify TLS before planning.

```sh
curl --cacert "$SSL_CERT_FILE" "$PROXMOX_API_URL"
tofu -chdir=terraform init -backend-config=../.secrets/gcs.tfbackend
tofu -chdir=terraform validate
tofu -chdir=terraform plan
```

Check the plan for VM replacement, storage changes, DNS records, route
approvals and device key expiry. If disabled Cloudflare or Tailscale resources
are still in state, reconcile their ownership and credentials before applying.
Preserve the [existing remote access path](network.md#remote-access).
Run `tofu -chdir=terraform apply` and review the proposed changes again
before confirming.

## Before changing identity or trusted headers

Jellyfin requires successful LLDAP provisioning. The provisioner checks group
mutations against a fresh directory read. Errors confined to the AI groups
produce a startup warning so media remains available. **Treat those warnings
as a rollout blocker.** Provisioning adds memberships and never removes them.

Build the candidate verifier with the same private inputs as the guest.
From the repository root, run

```sh
HOMELAB_NETWORK_CONFIG="$PWD/.secrets/household-network.json" \
  nix build --impure --no-write-lock-file --no-link --print-out-paths \
  ./nix#nixosConfigurations.core.config.system.build.lldapProvision
```

Once the candidate closure is on the guest, run its
`bin/lldap-provision --verify` as root on the guest before switching and
again afterward. It authenticates with the existing LLDAP admin secret,
checks every declared membership and rejects unexpected `ai_admins` members.
It never sets passwords or changes the directory. The service's `--apply`
mode also synchronizes passwords and can affect Jellyfin when restarted.

Each password update sends the administrator token and user password through
an anonymous pipe to a [dedicated helper](../nix/modules/lldap-password-helper.nix).
The helper accepts no command-line arguments and runs with an empty environment.
When updating LLDAP, review the [stdin patch](../nix/modules/lldap-password-stdin.patch)
and run `nix build --no-link ./nix#checks.x86_64-linux.lldap-password` to test
password changes against a temporary loopback server with synthetic accounts.

Before changing persistent state, verify SQLite-consistent backups of LLDAP
and Open WebUI, the matching LLDAP server key and Home Assistant authentication
files. Protect them as credentials. Record the working generation and account
roles privately. Review the candidate dry activation and wait for idle media
sessions before a switch that can interrupt playback.

Establish and verify directory access before enabling new role forwarding.
Open WebUI can persist a lower role on sign-in, even for its last administrator.
Use fresh Authelia sessions to check trusted groups and the effective upstream
role against an isolated test upstream before allowing sign-ins. Confirm the
persisted roles again afterward. If verification fails, keep sign-ins on hold
while correcting the role source. A system rollback leaves directory changes,
synchronized passwords and database roles in place. Recover those separately.

## Deploy lab-core

Verify root SSH access with the provisioning key and confirm the
[guest can decrypt its secrets](private-inputs.md#service-secrets).
From the repository root, choose **one** deployment route.

| Connection | Recipe | Equivalent from `nix/` | SSH target |
| --- | --- | --- | --- |
| LAN | `just deploy` | `nix run .#deploy-core` | `ip` |
| Tailscale | `just deploy-tailscale` | `nix run .#deploy-core-tailscale` | `tailscaleSshHost` |

Both commands activate the same system and may restart services. They read
`../.secrets/household-network.json` and the adjacent `deployment.json`.
Set `HOMELAB_NETWORK_CONFIG` to use a different network file. The wrapper
uses Nix 2.30 with the packaged deploy-rs CLI and enables magic rollback.

### Inspect the running guest

Set `LAB_CORE_HOST` to the guest SSH address and run `just doctor` before
or after deployment. It requires a trusted SSH host key, noninteractive root
access and the private network and deployment files. Diagnostics and
deployment resolve relative `HOMELAB_NETWORK_CONFIG` paths from `nix/`
and follow symlinks before looking for the adjacent `deployment.json`.

The report includes the active system, generation, failed units, disk and
inode usage, memory pressure, unhealthy containers, service health and firing
Prometheus alerts. It verifies the external filesystem UUID and both bind
mounts against the kernel mount table before inspecting disk usage. A missing
or incorrect mount, failed probe or firing alert returns a nonzero exit code.
Independent probes continue after an individual failure.
Verify affected [services](services.md) from a client too, including sign-in
and data access.

### Deploy with Podman

If Nix is unavailable locally, create the persistent store volume once and
run the container from the repository root. The container can read the
checkout and SSH directory. Use a trusted image and adjust the key path.

```sh
podman volume create homelab-nix-store

podman run --rm \
  -e 'NIX_CONFIG=experimental-features = nix-command flakes' \
  -v homelab-nix-store:/nix \
  -v "$PWD":/workspace \
  -v "$HOME/.ssh":/root/.ssh:ro \
  -w /workspace/nix \
  docker.io/nixos/nix:latest \
  nix run .#deploy-core -- --ssh-opts '-i /root/.ssh/id_ed25519 -F /dev/null'
```

## Optional Proxmox helpers

The `scripts/proxmox-*` units and scripts are standalone examples for laptop
console blanking and detached bridge uplinks. Install matching Python scripts
under `/usr/local/libexec`. The recovery unit reads a root-owned
`/etc/proxmox-uplink-recovery.env` containing `UPLINK`, `BRIDGE` and
`TAGGED_VLANS` (a quoted space-separated list). Verify those values against
the host configuration before enabling the timer. Existing installed units
are independent of this checkout.
