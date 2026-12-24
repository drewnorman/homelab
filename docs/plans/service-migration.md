# Separating infrastructure and application services

The [current deployment](../../README.md) runs services on one VM. Use this
checklist if those roles move to separate hosts. Keep the inventory of
interfaces, disks, addresses, device identities, backups and rollback
commands private.

1. **Establish a baseline.** Record the existing VM and storage bindings. Verify a restore from backup, independent console access and the current DNS and application paths. Stop if an OpenTofu plan would replace an existing VM or detach its data.
2. **Change one dependency at a time.** Move the gateway separately from the application workloads. Test routing, DHCP, isolation and recovery with application hosts offline. Restore the previous gateway configuration if those checks fail.
3. **Stage the new service host.** Give it separate SSH and SOPS identities. Verify monitoring and remote access before changing DNS. Keep the previous route and resolver available during the transition.
4. **Cut over identity and ingress.** Quiesce writers before copying persistent state. Preserve account mappings and keys. Test allowed and denied sign-ins, certificate validation, WebSockets and media playback from each intended network.
5. **Verify rollback and independence.** Keep the prior host recoverable until a cold boot and an outage test pass. Back up the final private configuration separately.
