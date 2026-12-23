"""Export selected cgroup v2 gauges in node exporter's textfile format."""

from pathlib import Path
import re
import sys


def cgroup(unit, root):
    name = unit.removeprefix("podman-")
    if name == unit:
        return root / "sys/fs/cgroup/system.slice" / f"{unit}.service"

    # NixOS writes a fresh ID on each Podman start. The systemd wrapper
    # accounts for conmon, while the actual workload lives in machine.slice.
    cid = (root / "run" / name / "ctr-id").read_text().strip()
    if not re.fullmatch(r"[0-9a-f]{64}", cid):
        raise ValueError(f"Invalid container ID for {name}")
    return root / "sys/fs/cgroup/machine.slice" / f"libpod-{cid}.scope"


def ffmpeg_anon(group, root):
    # Only read process status, never command lines or environment variables.
    total = 0
    for pid in (group / "container/cgroup.procs").read_text().split():
        try:
            status = (root / "proc" / pid / "status").read_text()
        except (FileNotFoundError, ProcessLookupError):
            continue
        if status.startswith("Name:\tffmpeg\n"):
            for line in status.splitlines():
                if line.startswith("RssAnon:"):
                    total += int(line.split()[1]) * 1024
    return total


def collect(units, root=Path("/")):
    print("# HELP homelab_service_memory_bytes Anonymous or shared memory charged to a service in bytes.")
    print("# TYPE homelab_service_memory_bytes gauge")
    print("# HELP homelab_service_memory_current_bytes Total cgroup memory including file cache and kernel memory.")
    print("# TYPE homelab_service_memory_current_bytes gauge")
    print("# HELP homelab_frigate_ffmpeg_anonymous_bytes Sum of anonymous RSS for Frigate FFmpeg processes.")
    print("# TYPE homelab_frigate_ffmpeg_anonymous_bytes gauge")
    for unit in units:
        try:
            group = cgroup(unit, root)
            stats = dict(line.split() for line in (group / "memory.stat").read_text().splitlines())
            current = int((group / "memory.current").read_text())
            name = unit.removeprefix("podman-")
            for kind in ("anon", "shmem"):
                print(f'homelab_service_memory_bytes{{service="{name}",kind="{kind}"}} {int(stats[kind])}')
            print(f'homelab_service_memory_current_bytes{{service="{name}"}} {current}')
            if unit == "podman-frigate":
                print(f"homelab_frigate_ffmpeg_anonymous_bytes {ffmpeg_anon(group, root)}")
        except FileNotFoundError:
            # A stopped or restarting service should disappear, not report zero.
            continue


if __name__ == "__main__":
    collect(sys.argv[1:])
