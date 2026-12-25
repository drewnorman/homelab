"""Export selected cgroup v2 gauges in node exporter's textfile format."""

from collections import Counter, defaultdict
import os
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


# Linux truncates comm to 15 bytes. Keep labels independent of PIDs, stream
# names and camera configuration. Never read command lines or environments.
WORKERS = {
    "frigate.capture": "capture",
    "frigate.process": "processing",
    "frigate.recordi": "recording",
    "frigate.detecto": "detection",
    "frigate.output": "output",
    "frigate.review_": "review",
    "frigate.embeddi": "embeddings",
    "frigate.audio_m": "audio",
    "go2rtc": "go2rtc",
}


def process_group(name, parent):
    if name == "ffmpeg":
        role = {"frigate.capture": "capture", "frigate.output": "output"}
        return "ffmpeg_" + role.get(parent, "other")
    if name in ("python", "python3"):
        return "main" if parent == "s6-supervise" else "python_workers"
    return WORKERS.get(name, "other")


def ffmpeg_age(proc, uptime):
    # Field 22 follows the parenthesized comm, which can itself contain ')'.
    try:
        fields = (proc / "stat").read_text().rsplit(")", 1)[1].split()
        started = int(fields[19]) / os.sysconf("SC_CLK_TCK")
        return max(0, uptime - started)
    except (OSError, IndexError, ValueError):
        # A short-lived worker may exit between the status and stat reads.
        return None


def frigate_processes(group, root):
    processes = {}
    proc = root / "proc"
    uptime = float((proc / "uptime").read_text().split()[0])
    for pid in (group / "container/cgroup.procs").read_text().split():
        try:
            status = (proc / pid / "status").read_text(errors="replace")
        except (FileNotFoundError, ProcessLookupError, PermissionError):
            continue
        fields = dict(line.split(":", 1) for line in status.splitlines() if ":" in line)
        if "RssAnon" not in fields:  # e.g. a zombie
            continue
        processes[pid] = (
            fields["Name"].strip(),
            fields["PPid"].strip(),
            int(fields["RssAnon"].split()[0]) * 1024,
        )

    anonymous = Counter()
    counts = Counter()
    ages = defaultdict(list)
    ffmpeg_total = 0
    for pid, (name, ppid, memory) in processes.items():
        parent = processes[ppid][0] if ppid in processes else None
        label = process_group(name, parent)
        counts[label] += 1
        anonymous[label] += memory
        if name == "ffmpeg":
            ffmpeg_total += memory
            age = ffmpeg_age(proc / pid, uptime)
            if age is not None:
                ages[label].append(age)

    print(f"homelab_frigate_ffmpeg_anonymous_bytes {ffmpeg_total}")
    for label in sorted(counts):
        print(f'homelab_frigate_process_anonymous_bytes{{group="{label}"}} {anonymous[label]}')
    for label in sorted(counts):
        print(f'homelab_frigate_processes{{group="{label}"}} {counts[label]}')
    for label, samples in sorted(ages.items()):
        print(f'homelab_frigate_ffmpeg_age_seconds{{group="{label}",worker="youngest"}} {min(samples):.1f}')
        print(f'homelab_frigate_ffmpeg_age_seconds{{group="{label}",worker="oldest"}} {max(samples):.1f}')


def collect(units, root=Path("/")):
    print("# HELP homelab_service_memory_bytes Anonymous or shared memory charged to a service in bytes.")
    print("# TYPE homelab_service_memory_bytes gauge")
    print("# HELP homelab_service_memory_current_bytes Total cgroup memory including file cache and kernel memory.")
    print("# TYPE homelab_service_memory_current_bytes gauge")
    print("# HELP homelab_frigate_ffmpeg_anonymous_bytes Sum of anonymous RSS for Frigate FFmpeg processes.")
    print("# TYPE homelab_frigate_ffmpeg_anonymous_bytes gauge")
    print("# HELP homelab_frigate_process_anonymous_bytes Anonymous RSS by process group, including shared anonymous pages per process.")
    print("# TYPE homelab_frigate_process_anonymous_bytes gauge")
    print("# HELP homelab_frigate_processes Live Frigate processes by group.")
    print("# TYPE homelab_frigate_processes gauge")
    print("# HELP homelab_frigate_ffmpeg_age_seconds Age of the youngest and oldest FFmpeg workers by parent role.")
    print("# TYPE homelab_frigate_ffmpeg_age_seconds gauge")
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
                frigate_processes(group, root)
        except FileNotFoundError:
            # A stopped or restarting service should disappear, not report zero.
            continue


if __name__ == "__main__":
    collect(sys.argv[1:])
