# Service directory

Start at `https://lab.example.org` for Dashy. Replace `lab.example.org` with
the private domain throughout these guides. Each name below is a subdomain,
so `watch` means `https://watch.lab.example.org`. See [DNS and HTTPS](network.md)
if the portal is unreachable.

| Name or alias | Service | Access |
| --- | --- | --- |
| Apex domain | Dashy portal | `homelab_admins` or `media` |
| `auth`, `sso` | Authelia | Sign-in page |
| `users` | LLDAP | LLDAP login |
| `dns`, `adguard` | AdGuard Home | `homelab_admins` |
| `grafana`, `status`, `logs` | [Grafana and Loki](monitoring.md) | `homelab_admins` |
| `prometheus`, `metrics` | Prometheus | `homelab_admins` |
| `alerts` | Alertmanager | `homelab_admins` |
| `house` (`assistant` redirects here) | [Home Assistant](home-assistant.md) | Native login from Trusted, Tailscale or loopback |
| `cams` | [Frigate](cameras.md) | `homelab_admins` |
| `ai` | [Open WebUI](ai.md) | `ai_users` |
| `watch`, `jellyfin` | Jellyfin | Application login |
| `catalog`, `jellyseerr` | [Seerr requests](media.md) | Application login |
| `movies`, `radarr` | Radarr | `media` |
| `tv`, `sonarr` | Sonarr | `media` |
| `indexers`, `prowlarr` | Prowlarr | `homelab_admins` |
| `subtitles`, `bazarr` | Bazarr | `media` |
| `torrents`, `qbittorrent` | [qBittorrent](media.md#qbittorrent) | `media` |

Group names refer to [LLDAP memberships](private-inputs.md#service-secrets)
checked by Authelia. Dashy uses the authenticated user to hide sections.
Enforce access at the service route even when a link is hidden.

## Change a service

Start at [default.nix](../nix/hosts/core/default.nix) for imports, packages,
Podman and directory rules. [settings.nix](../nix/hosts/core/settings.nix)
defines shared endpoints and the SSD path. Each module keeps its service,
startup scripts and secret declarations together.

| Area | Source under [nix/hosts/core/](../nix/hosts/core/) |
| --- | --- |
| DNS, Tailscale, firewall and mounts | [networking.nix](../nix/hosts/core/networking.nix), [storage.nix](../nix/hosts/core/storage.nix) |
| LLDAP, Authelia, nginx and ACME | [identity.nix](../nix/hosts/core/identity.nix), [ingress.nix](../nix/hosts/core/ingress.nix) |
| Portal and shared nginx assets | [dashy.nix](../nix/hosts/core/dashy.nix), [dashy-config.nix](../nix/hosts/core/dashy-config.nix) |
| Metrics, alerts and logs | [monitoring.nix](../nix/hosts/core/monitoring.nix), [dashboards.nix](../nix/hosts/core/dashboards.nix), [logging.nix](../nix/hosts/core/logging.nix) |
| Network telemetry | [network-monitoring.nix](../nix/hosts/core/network-monitoring.nix), [network-snmp.nix](../nix/hosts/core/network-snmp.nix) |
| Home automation and cameras | [home-assistant.nix](../nix/hosts/core/home-assistant.nix), [mqtt.nix](../nix/hosts/core/mqtt.nix), [frigate.nix](../nix/hosts/core/frigate.nix) |
| Voice and chat | [voice.nix](../nix/hosts/core/voice.nix), [ai.nix](../nix/hosts/core/ai.nix) |
| Playback, requests and indexers | [jellyfin.nix](../nix/hosts/core/jellyfin.nix), [media.nix](../nix/hosts/core/media.nix) |
| Subtitles, downloads and API provisioning | [bazarr.nix](../nix/hosts/core/bazarr.nix), [qbittorrent.nix](../nix/hosts/core/qbittorrent.nix), [media-integrations.nix](../nix/hosts/core/media-integrations.nix) |

[Check and deploy the guest](deployment.md) after editing. Back up application
databases and content separately. For a future split across hosts, see the
[service migration plan](plans/service-migration.md).
