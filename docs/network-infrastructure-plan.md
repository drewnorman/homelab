# Home network migration principles

This plan describes the migration design and verification sequence. See the [README](../README.md#household-network) for the current network roles. The detailed household topology, port map, purchase list, and recovery notes are kept in private operational notes.

## Intended architecture

Connect the ISP handoff to a dedicated OPNsense gateway for WAN routing, DHCP, DNS, and firewalling. Keep application services on the virtualization host. Use a managed switch and wireless access point with separate management, trusted, IoT, and guest networks. Retire the existing router at cutover. Keep management access private.

## Cutover and verification

1. Inventory current WAN settings, DHCP reservations, Wi-Fi settings, cabling, and device addresses. Export configuration backups before changing anything.
2. Prepare and test the new gateway on an isolated network. Verify its physical ports and direct-cable management access, then confirm tagged VLANs, DHCP, DNS, firewall rules, and the access point before connecting it to the production LAN.
3. Cut over in one local maintenance window with only one active DHCP server per network. Use a phone hotspot for the admin laptop if independent internet access is needed while the ISP handoff moves.
4. Verify internet access, local DNS names, application routes, camera streams, and remote access from the intended clients. Test with the virtualization host offline to confirm the gateway still provides basic network services.
5. Export the verified gateway, switch, and access point configurations. Test UPS shutdown behavior when the UPS is added. Keep physical port and recovery details in private notes.

The public NixOS and OpenTofu configuration documents the current application deployment. Operational details that identify household devices or physical port placement belong in private notes.
