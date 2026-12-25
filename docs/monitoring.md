# Monitoring and alerts

Open `https://grafana.lab.example.org` (alias `status`) for dashboards,
`https://prometheus.lab.example.org` for queries and
`https://alerts.lab.example.org` for Alertmanager. All three require
`homelab_admins` through Authelia. **The probes and notifications run on
`lab-core`.** During a VM outage, check OPNsense directly.

## Host and service health

[Prometheus](../nix/hosts/core/monitoring.nix) uses node exporter and
blackbox exporter to track failed units, filesystem usage and read-only
mounts, endpoint availability, latency and TLS expiry. Start with Homelab
Overview in [Grafana](../nix/hosts/core/dashboards.nix), then open the
host, service or storage dashboard.

On **Host Health**, compare **Memory Pressure (Full Stalls)** with the two
service memory charts. The first adds anonymous memory and shared memory
(including tmpfs). The second shows the full cgroup charge including file
cache and kernel memory. The FFmpeg line estimates anonymous RSS across
Frigate's FFmpeg processes and overlaps the Frigate total. Do not add it
to the service totals.

The unprivileged [memory collector](../nix/modules/service-memory.nix) samples every 30 seconds. The
node exporter reads `/run/prometheus-node-exporter/memory.prom`. Service
names stay stable across Podman restarts. Stopped services drop out at the
next sample. To check for stale data, query
`time() - node_textfile_mtime_seconds{file="/run/prometheus-node-exporter/memory.prom"}`
in Prometheus. Check `homelab-memory.timer` and `journalctl -u homelab-memory` if the sample
is more than two minutes old.

### Frigate process memory

On **Host Health**, compare anonymous RSS with process counts over the same
interval. A rising line with a stable worker count is worth investigating.
Shared anonymous pages can count once per process, especially for forked
Python workers. Use the service chart for total memory charged to Frigate.
The collector runs as node-exporter and needs no access to process memory
maps, command lines, camera URLs or environment variables.

| Metric | Interpretation |
| --- | --- |
| `homelab_frigate_process_anonymous_bytes` | Sum of anonymous RSS within each process group. `main` is the supervised Python process. Detached or unrecognized workers fall back to bounded groups. |
| `homelab_frigate_processes` | Number of observed processes per group. Groups disappear when no workers remain. |
| `homelab_frigate_ffmpeg_age_seconds` | Youngest and oldest observed FFmpeg worker ages per parent role. A new worker resets the youngest age even if the count stays flat. |

The labels `ffmpeg_capture` and `ffmpeg_output` identify the parent worker
type. `ffmpeg_other` covers unknown or missing parents. The original FFmpeg
line includes all three. Compare age drops with RSS drops to spot worker
turnover. A 30-second sample can miss short-lived workers.

## Network telemetry

[Network probes](../nix/hosts/core/network-monitoring.nix) and
[SNMP collection](../nix/hosts/core/network-snmp.nix) use the
`networkMonitoring` section of `.secrets/household-network.json`.

Open **Network Overview** from Homelab Overview for the gateway, switch, and AP
dashboards. The wired checks from `lab-core` measure the gateway's TCP DNS
listener, two public IPv4 targets, and local and public DNS answers. The
internet probe charts use the `lab-core` vantage point. OPNsense Reporting →
Health shows the gateway's own monitoring results.

Enable collection before turning on alerts.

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
   failure warnings through Alertmanager.

## Slack notifications

Alertmanager sends warning and critical alerts to a Slack incoming webhook.
Informational alerts stay in the monitoring UI. Set `SLACK_WEBHOOK_URL` in
`.env` before [initial bootstrap](private-inputs.md#service-secrets).
To change the destination later, edit `slack-webhook-url` in the encrypted
`nix/secrets/edge.yaml` and redeploy.

## Logs and traffic

[Grafana Alloy](../nix/hosts/core/logging.nix) forwards the systemd journal
to Loki. Open `https://logs.lab.example.org/explore` and select Loki.

| Find | LogQL |
| --- | --- |
| VM journal | `{job="systemd-journal"}` |
| Service output | `{unit="nginx.service"}` or `{unit="qbittorrent.service"}` |
| Errors | `{level="err"}` |
| Gateway | `{job="opnsense"}` |
| Firewall events | `{job="opnsense",syslog_identifier="filterlog"}` |
| DHCP events | `{job="opnsense",syslog_identifier="dnsmasq-dhcp"}` |

OPNsense sends RFC 5424 syslog over TCP 1514. Alloy listens on the VM's LAN
address and the firewall allows only the gateway. Local gateway logs remain
available during a collector outage.

OPNsense exports NetFlow v9 from the Trusted VLAN to `lab-core` on UDP 2055.
The collector accepts flows from the gateway's LAN address and retains up to
seven days or 1 GiB. As root on `lab-core`, set `trusted_cidr` to the Trusted
subnet. These reports rank cross-subnet downloads and uploads by bytes.

```sh
nfdump -R /var/lib/netflow -s dstip/bytes -n 10 "dst net $trusted_cidr and not src net $trusted_cidr"
nfdump -R /var/lib/netflow -s srcip/bytes -n 10 "src net $trusted_cidr and not dst net $trusted_cidr"
```
