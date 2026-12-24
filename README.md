# Homelab

`lab-core` is a NixOS VM on Proxmox. It runs the household service portal,
authentication, monitoring, Home Assistant, cameras, media and AI. OPNsense
handles routing, firewalling, DHCP and local DNS.

**The external SSD is excluded from VM backups.** Back up [media, downloads
and camera recordings](docs/media.md#external-storage) separately. Keep
private deployment inputs and application data backed up outside Git.

## Where to start

| Task | Guide |
| --- | --- |
| Set up a checkout, edit secrets, check commits or merge a PR | [Private inputs and publication](docs/private-inputs.md) |
| Check a change, provision the VM or deploy NixOS | [Deployment](docs/deployment.md) |
| Find a service, its login policy or its NixOS module | [Service directory](docs/services.md) |
| Troubleshoot DNS, issue certificates or review Tailscale routes | [Network and remote access](docs/network.md) |
| Check dashboards, alerts, logs and traffic | [Monitoring](docs/monitoring.md) |
| Manage household automations, TV status or local voice | [Home Assistant](docs/home-assistant.md) |
| Configure streams, recordings and MQTT | [Frigate and Thingino](docs/cameras.md) |
| Request media, manage downloads or replace the SSD | [Media and storage](docs/media.md) |
| Manage Open WebUI, OpenAI access or Gmail | [Homelab AI](docs/ai.md) |

Run `just` to list recipes and `just install-hooks` once per checkout.
Use `just check` while editing and `just preflight` after committing.
Both use public examples and leave the running VM alone.
**`just deploy` activates the private configuration on the VM.**
[Review the deployment steps](docs/deployment.md#deploy-lab-core) first.

## Where to make a change

| Source | Owns |
| --- | --- |
| [OpenTofu](terraform/) | Proxmox VM, SSD attachment and optional Cloudflare and Tailscale settings |
| [OpenAI](terraform/openai/) and [YouTube](terraform/youtube/) | Separate projects and API resources with independent state |
| [Nix flake](nix/flake.nix) and [host registry](nix/lib/hosts.nix) | Guest build, template assumptions and deploy-rs targets |
| [Host configuration](nix/hosts/core/) and [shared modules](nix/modules/) | Guest networking, storage, services and provisioning |
| [Service assets](nix/assets/) and [encrypted secrets](nix/secrets/) | Application templates, dashboards and credentials |
| [Recipes](justfile), [scripts](scripts/) and [tests](tests/) | Privacy checks, publication checks and operator tools |
