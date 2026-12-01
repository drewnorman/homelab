#!/usr/bin/python3
"""Restore Norman's USB Ethernet port after it returns detached from vmbr0."""

import json
import subprocess
import sys
import time
from pathlib import Path


UPLINK = Path("/sys/class/net/enp62s0u1")
BRIDGE = Path("/sys/class/net/vmbr0")
LAST_ATTEMPT = Path("/run/norman-uplink-recovery/last-attempt")
RETRY_INTERVAL = 60
EXPECTED_VLANS = {10, 20}


def detached_interface_index():
    if not BRIDGE.is_dir() or (UPLINK / "master").is_symlink():
        return None

    try:
        return (UPLINK / "ifindex").read_text().strip()
    except FileNotFoundError:
        return None


def recover():
    interface_index = detached_interface_index()
    if interface_index is None:
        return 0

    now = time.monotonic()
    try:
        if now - float(LAST_ATTEMPT.read_text()) < RETRY_INTERVAL:
            return 0
    except (FileNotFoundError, ValueError):
        pass
    LAST_ATTEMPT.write_text(f"{now}\n")

    config = subprocess.check_output(
        ["/usr/sbin/ifquery", BRIDGE.name], text=True, timeout=5
    )
    settings = {tuple(line.split()) for line in config.splitlines()}
    expected_settings = {("bridge-ports", UPLINK.name), ("bridge-vlan-aware", "yes")}
    if not expected_settings.issubset(settings):
        print(f"{UPLINK.name} is no longer the configured uplink of {BRIDGE.name}.")
        return 1

    if detached_interface_index() != interface_index:
        return 0

    print(f"Reattaching {UPLINK.name} to {BRIDGE.name}.", flush=True)
    subprocess.run(["/usr/sbin/ifup", UPLINK.name], check=True, timeout=15)

    output = subprocess.check_output(
        ["/usr/sbin/bridge", "-j", "vlan", "show", "dev", UPLINK.name], timeout=5
    )
    ports = json.loads(output)
    tagged_vlans = {
        entry["vlan"]
        for port in ports
        for entry in port["vlans"]
        if "Egress Untagged" not in entry.get("flags", [])
    }
    if (UPLINK / "master").resolve().name != BRIDGE.name or (
        not EXPECTED_VLANS.issubset(tagged_vlans)
    ):
        print(f"Recovery did not restore {UPLINK.name} on {BRIDGE.name} with VLANs 10 and 20.")
        return 1

    print(f"Restored {UPLINK.name} on {BRIDGE.name} with tagged VLANs 10 and 20.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(recover())
    except (OSError, subprocess.SubprocessError, ValueError) as error:
        sys.exit(f"Uplink recovery failed: {error}")
