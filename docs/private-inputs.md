# Private inputs and publication

This repository is public. Keep deployment values in ignored files, credentials
in SOPS and physical topology, device mappings and incident timelines in
private operational notes. Back up all three independently. Git ignores
`notes/` and `.secrets/`. Neither directory is a backup.

## Prepare a checkout

Run `just install-hooks` from the repository root to set the checkout's
`core.hooksPath` to `.githooks`. This enables both the commit and pre-push
checks. Use a complete Conventional Commit subject on the first line, such
as `fix(storage): check media mounts`. Git merges and standard `Revert` and
`Reapply` subjects are supported. Use your GitHub noreply email for authors,
committers and annotated taggers. Check the effective identities with
`git var GIT_AUTHOR_IDENT` and `git var GIT_COMMITTER_IDENT` before committing.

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

After committing, verify your local `origin/master` and run `just preflight`.
It runs `just check-commits` and `just check-publish` for `origin/master..HEAD`
before the [local checks and guest build](deployment.md#check-a-change).
Pass a different verified ancestor to any of these three commands if needed.
Use `just check-publish full` for every commit reachable from HEAD.
`check-publish` and `preflight` require a clean tracked checkout and full
history. They inspect identities, messages and intermediate files. The
recipes never fetch or push Git refs.

The `commits` CI job checks the recorded author and committer of every
commit in the selected range, including merges. Only non-merge commits
need conventional subjects. On pull requests CI checks the proposed
commits. On pushes to `master` it also audits the newly published merge
identity. Failures identify the commit and field without printing addresses.

The pre-push hook reads Git's proposed ref updates and checks each outgoing
tip, even when it differs from HEAD. It compares existing refs with the
advertised remote tip. For new branches and tags it uses the local tracking
ref for that remote's `master`. Fetch and verify that base first. Missing
bases, a new remote `master` and non-commit targets stop publication.
The hook scans annotated tag messages and tagger identities too. It needs
full history for outgoing objects but allows unrelated staged or unstaged
edits. Empty and deletion-only updates have no content to scan. The hook
does not build the guest.

Both checks run Gitleaks and look for private identifiers, password hashes,
image metadata, unexpected secret files and SOPS recipient mismatches. They
suppress matched lines and never decrypt credentials. Review filenames,
topology, roles, images and nonstandard inputs separately. A passing check
covers only the files or revisions inspected.

## Merge a reviewed pull request

Check out the PR tip, review it locally, then run `just merge <PR-number>`
from that checkout. **This performs a live merge.** Nix supplies Python.
Sign in to the GitHub CLI, point `origin` at `drewnorman/homelab` over SSH
or HTTPS, and configure Git `user.email` with your account's noreply address.

The recipe requires an open, ready PR targeting `master`, a clean merge
status and successful `commits`, `nix` and `opentofu` jobs. The PR head must
match local `HEAD`. If the PR has changed, review the new commits before
trying again. The recipe pins that SHA and sets the merge author email
when requesting a merge commit. It never bypasses branch protection or
marks drafts ready.

GitHub lets the recipe pin the head SHA only. After publication the recipe
checks the target branch, both parents and the author and committer addresses.
Follow the printed commit checks link for the CI result. If verification fails,
inspect the PR before retrying. The recipe cannot undo a published merge.
Merging through the GitHub website or another client skips these local
guards. The CI identity audit runs after publication in that case too.
