# Household network and remote access

OPNsense routes and filters traffic between the Management, Trusted, IoT and
Guest VLANs. Dnsmasq serves IPv4 DHCP. Unbound handles household DNS,
filtering and local service names. A separate Dnsmasq DNS listener supports
two devices with restricted cloud access. Keep reservations, firewall
exceptions, port maps, recovery commands and configuration exports private.

## Check DHCP and DNS

1. Before a handoff, export the working configuration and verify local
   console access to the gateway and Proxmox. Keep one DHCP server active
   per network. AdGuard Home's DHCP server stays disabled.
2. Renew a client lease on each affected network. Check the assigned
   address, gateway and resolver. After an address change, verify host
   mappings and management URLs from that client.
3. Repeat fresh local and public lookups over UDP and TCP, with and without
   EDNS. Compare the client's configured DNS path with direct queries to
   the resolver. Cached answers can hide intermittent relay failures.
4. Check [service URLs](services.md), camera streams and network isolation.
   If only off-site access fails, check tailnet credentials, route approval
   and split DNS separately. Compare [VM probes and gateway logs](monitoring.md#network-telemetry).

## Private HTTPS

Unbound resolves `lab.example.org` and `*.lab.example.org` to `lab-core`.
[nginx](../nix/hosts/core/ingress.nix) serves the configured virtual hosts.
NixOS ACME obtains a Let's Encrypt certificate for both names using temporary
Cloudflare TXT records at `_acme-challenge.lab.example.org`. Keep the address
records internal. DNS-01 requires no public inbound HTTP or HTTPS access.

1. Create a Cloudflare token with Zone Read and DNS Edit for the actual zone.
   Set `acmeEmail` in `.secrets/deployment.json` and the Cloudflare variables
   in [`.env`](../.env.example) before [bootstrap](private-inputs.md#service-secrets).
   ACME reads the `cloudflare-dns-api-token` environment file from
   `nix/secrets/edge.yaml`. Its content must include the
   `CLOUDFLARE_DNS_API_TOKEN=` prefix.
2. For optional [public DNS management](../terraform/dns.tf), set
   `cloudflare_zone_name` and enable `enable_cloudflare_dns` only after
   configuring credentials. A blank `cloudflare_zone_id` selects lookup by
   name. Review the [default CAA records](../terraform/variables.tf) for
   the zone, lab subdomain and wildcard before applying.
3. When adding an application, configure its upstream, aliases and access
   policy in [ingress and identity](services.md#change-a-service). Verify
   the certificate and allowed and denied access from the intended networks.
   Certificate state lives under `/var/lib/acme/`. nginx reloads on renewal.

## Remote access

**Keep the existing `lab-core` routes and AdGuard Home split DNS in place.**
[The VM](../nix/hosts/core/networking.nix) advertises the private routes
and uses the gateway for its own DNS. OPNsense is staged as a replacement
subnet router for Management and Trusted. Gateway route approval is on hold
until the packaged Disable SNAT fix is verified to preserve client source
addresses and enforce the assigned interface's firewall rules.

Review route approvals, policy publication, resolver changes and legacy
route retirement separately. Use the private cutover runbook to test admin
and family access over cellular before retiring the VM path. A successful
LAN check does not establish that remote access works.

### OpenTofu settings

[OpenTofu](../terraform/tailscale.tf) can manage the auth key, MagicDNS,
split DNS, device routes and key expiry. For an enrolled lab, preserve the
existing settings in the [private inputs](private-inputs.md).

- Set `TF_VAR_tailscale_api_key` and `TF_VAR_tailscale_tailnet` in `.env`.
  With `enable_tailscale_management = true`, set
  `tailscale_split_dns_nameserver_ip` to the current resolver.
- Keep `enable_tailscale_core_device_management = true` for an already
  managed VM. Match `tailscale_core_routes` to the approved routes and
  `tailscaleRoutes` in the household JSON. Review the plan for changes to
  DNS, routes or device key expiry before applying.
- For initial enrollment, use the sensitive `tailscale_core_auth_key`
  output or an admin-console auth key for `TAILSCALE_AUTH_KEY` at bootstrap.
  The VM reads `tailscale-auth-key` from the encrypted `nix/secrets/edge.yaml`.

Set `LAB_CORE_HOST` to the VM's LAN address to inspect the local
advertisement, forwarding and listeners.

```sh
ssh "root@$LAB_CORE_HOST" 'tailscale status; tailscale debug prefs'
ssh "root@$LAB_CORE_HOST" 'sysctl net.ipv4.ip_forward; ss -lntup | grep -E ":(53|80|443)[[:space:]]"'
```
