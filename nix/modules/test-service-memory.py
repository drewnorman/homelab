import contextlib
import importlib.util
import io
import os
from pathlib import Path
import tempfile
import unittest


path = os.environ.get("SERVICE_MEMORY_MODULE", Path(__file__).with_name("service-memory.py"))
spec = importlib.util.spec_from_file_location("service_memory", path)
collector = importlib.util.module_from_spec(spec)
spec.loader.exec_module(collector)


class ServiceMemoryTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        cid = self.root / "run/frigate/ctr-id"
        cid.parent.mkdir(parents=True)
        cid.write_text("a" * 64)
        self.group = collector.cgroup("podman-frigate", self.root)
        (self.group / "container").mkdir(parents=True)
        (self.group / "memory.current").write_text("8192")
        (self.group / "memory.stat").write_text("anon 4096\nshmem 1024\n")
        (self.root / "proc").mkdir()
        (self.root / "proc/uptime").write_text("1000.0 0.0\n")

    def process(self, pid, name, parent, kib, age=None):
        proc = self.root / "proc" / str(pid)
        proc.mkdir()
        (proc / "status").write_text(
            f"Name:\t{name}\nPPid:\t{parent}\nRssAnon:\t{kib} kB\n"
        )
        if age is not None:
            ticks = (1000 - age) * os.sysconf("SC_CLK_TCK")
            (proc / "stat").write_text(f"{pid} (name ) with spaces) S " + "0 " * 18 + str(ticks))

    def metrics(self, pids):
        (self.group / "container/cgroup.procs").write_text(pids)
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            collector.collect(["podman-frigate"], self.root)
        lines = [line for line in out.getvalue().splitlines() if not line.startswith("#")]
        values = dict(line.split() for line in lines)
        self.assertEqual(len(values), len(lines))
        return values

    def test_workers_and_legacy_totals(self):
        self.process(1, "s6-supervise", 0, 1)
        self.process(2, "python3", 1, 100)
        self.process(3, "python3", 2, 40)
        self.process(4, "frigate.capture", 2, 20)
        self.process(5, "frigate.output", 2, 15)
        self.process(6, "ffmpeg", 4, 2, age=20)
        self.process(7, "ffmpeg", 4, 3, age=100)
        self.process(8, "ffmpeg", 5, 1, age=5)
        m = self.metrics("8 7 6 5 4 3 2 1")
        self.assertEqual(m['homelab_service_memory_bytes{service="frigate",kind="anon"}'], "4096")
        self.assertEqual(m['homelab_service_memory_current_bytes{service="frigate"}'], "8192")
        self.assertEqual(m['homelab_frigate_ffmpeg_anonymous_bytes'], "6144")
        for group, kib in [("main", 100), ("python_workers", 40),
                           ("ffmpeg_capture", 5), ("ffmpeg_output", 1)]:
            self.assertEqual(m[f'homelab_frigate_process_anonymous_bytes{{group="{group}"}}'], str(kib * 1024))
        self.assertEqual(m['homelab_frigate_processes{group="ffmpeg_capture"}'], "2")
        for worker, age in [("youngest", "20.0"), ("oldest", "100.0")]:
            self.assertEqual(m[f'homelab_frigate_ffmpeg_age_seconds{{group="ffmpeg_capture",worker="{worker}"}}'], age)

    def test_missing_process_parent_and_stat(self):
        self.process(1, "ffmpeg", 99, 12)
        self.process(2, "private-name", 0, 1)
        m = self.metrics("99 1 2")
        self.assertEqual(m["homelab_frigate_ffmpeg_anonymous_bytes"], "12288")
        self.assertEqual(m['homelab_frigate_processes{group="ffmpeg_other"}'], "1")
        self.assertNotIn("private-name", str(m))
        self.assertNotIn("age_seconds", str(m))
        self.assertEqual(self.metrics("")["homelab_frigate_ffmpeg_anonymous_bytes"], "0")

    def test_truncated_worker_names(self):
        for comm, label in [("frigate.detecto", "detection"), ("frigate.recordi", "recording"),
                            ("frigate.process", "processing"), ("go2rtc", "go2rtc")]:
            self.assertEqual(collector.process_group(comm, "python3"), label)


if __name__ == "__main__":
    unittest.main()
