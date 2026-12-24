# Provisioning and deployment

OpenTofu manages the Proxmox VM. The [Nix flake](../nix/flake.nix) builds
its operating system and deploy-rs activates it over SSH. For a guest-only
change, [check the build](#check-a-change) and [deploy lab-core](#deploy-lab-core).
Host self-upgrade is disabled.

Run commands from the repository root unless a step specifies another
directory. Prepare the [private inputs](private-inputs.md) first for any
operation against the lab.

## Check a change

Stage the intended files so Git-based flake evaluation and the privacy
scanner include new files. These checks use the public examples and leave
the running VM alone.

```sh
just check-privacy
nix flake check ./nix
nix build ./nix#nixosConfigurations.core.config.system.build.toplevel --no-link
tofu fmt -check -recursive terraform
```

[CI](../.github/workflows/ci.yml) also tests the privacy scanner and validates
each OpenTofu root with locked providers and the backend disabled. Pushes
and pull requests to `master` require Conventional Commit subjects. Enable
the local hook with `git config core.hooksPath .githooks`. Follow the
[publication checks](private-inputs.md#before-publication) before pushing.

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

## Deploy lab-core

Verify root SSH access with the provisioning key and confirm the
[guest can decrypt its secrets](private-inputs.md#service-secrets).
From `nix/`, choose **one** deploy app.

| Connection | Command | SSH target |
| --- | --- | --- |
| LAN | `nix run .#deploy-core` | `ip` |
| Tailscale | `nix run .#deploy-core-tailscale` | `tailscaleSshHost` |

Both commands activate the same system and may restart services. They read
`../.secrets/household-network.json` and the adjacent `deployment.json`.
Set `HOMELAB_NETWORK_CONFIG` to use a different network file. The wrapper
uses Nix 2.30 with the packaged deploy-rs CLI and enables magic rollback.

Set `LAB_CORE_HOST` to the VM address and check the result. Verify affected
[services](services.md) from a client, including sign-in and data access.

```sh
ssh "root@$LAB_CORE_HOST" 'systemctl --failed; findmnt -T /srv/media; findmnt -T /srv/downloads'
```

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
