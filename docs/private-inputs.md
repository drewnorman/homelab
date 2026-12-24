# Private inputs and publication

This repository is public. Keep deployment values in ignored files, credentials
in SOPS and physical topology, device mappings and incident timelines in
private operational notes. Back up all three independently. Git ignores
`notes/` and `.secrets/`. Neither directory is a backup.

## Prepare a checkout

For an existing lab, restore the private inputs from backup. For a new
installation, run these commands from the repository root in Bash. Replace
the examples, including `lab.example.org`, before using them.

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

Only source a trusted `.env`. Repeat the last three commands in each new
shell that needs the exported variables.

| Private file | What to check |
| --- | --- |
| [`.env`](../.env.example) | Proxmox token, CA path, SSH public key, provider credentials and bootstrap values |
| [`terraform/terraform.tfvars`](../terraform/terraform.tfvars.example) | Node, template, bridge, VLAN, VM sizing, network, disks and provider management flags |
| [`.secrets/gcs.tfbackend`](../terraform/gcs.tfbackend.example) | Existing GCS bucket shared by all three [OpenTofu roots](deployment.md#opentofu-state) |
| [`.secrets/household-network.json`](../nix/lib/household-network.example.json) | VM address and gateway, Trusted subnet, Tailscale host and routes, cameras, TV and monitoring targets |
| [`.secrets/deployment.json`](../nix/lib/deployment.example.json) | Domain, ACME email, operator, SSH keys, household users and SSD path |

The links open the public examples. **Nix can copy both JSON inputs into the
store.** Keep passwords and tokens out of them and private builds off public
binary caches.

Match `ip`, `gateway` and `trustedCidr` to the VM network. The
[guest](../nix/modules/vm-common.nix) uses a fixed /24 prefix.
Keep `tailscaleRoutes` aligned with the [approved routes](network.md#remote-access).
Match `domain` to `search_domain`, `externalStorageDevice` to
`core_vm_media_disk_path` and include `TF_VAR_ssh_public_key` in
`sshAuthorizedKeys` so the provisioning key still works after activation.

## Service secrets

The guest uses its Ed25519 SSH host key to decrypt runtime secrets. After
provisioning a new VM, verify its host key through the console and check
the corresponding age recipient in [nix/.sops.yaml](../nix/.sops.yaml).
If it changed, update the recipient and run `sops updatekeys` from `nix/`
on each affected runtime file before deployment. Keep the OpenAI Admin,
Thingino administrator and OPNsense secrets operator-only.

For initial bootstrap, configure the [Cloudflare and Tailscale credentials](network.md)
and [Slack webhook](monitoring.md#slack-notifications) in `.env`. Run
[`nix/secrets/setup.sh`](../nix/secrets/setup.sh) from the repository root
with Python 3 and SOPS available. It reads `.env`, prompts for missing
passwords and creates missing edge, LLDAP, Authelia and Open WebUI files.
Other services have separate encrypted files in [nix/secrets/](../nix/secrets/).

Edit existing credentials with `sops` from `nix/`. For an operator age
recipient derived from the SSH key, open a shell with `nix shell nixpkgs#ssh-to-age`.
This example edits the edge credentials without saving a second private key.

```sh
SOPS_AGE_KEY_CMD="ssh-to-age -private-key -i $HOME/.ssh/id_ed25519" sops secrets/edge.yaml
```

**`setup.sh --force` regenerates managed keys.** It requires decryption
access and preserves the OpenAI API key, Grafana secret key and unrelated
fields. Files are replaced individually, so a failure can leave earlier
files updated.

Keep the LLDAP admin password and Authelia bind password in sync. The
`primary` and `secondary` slots pair existing Home Assistant usernames with
their LLDAP password fields. Provisioning adds group memberships. To reduce
access, remove obsolete memberships in LLDAP and renew sessions.

## Before publication

Keep plaintext exports, plans, state and credentials out of Git. Re-encrypt
[household automations and dashboards](home-assistant.md#dashboard-and-phone-alerts)
before staging. Public SSH keys and age recipients can identify a deployment.

Stage the intended files and run `just check-privacy` before building. The
[scanner](../scripts/check-privacy.py) reads the index and tracked working files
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
