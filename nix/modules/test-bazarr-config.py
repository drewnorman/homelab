import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import yaml


MODULE = os.environ.get("BAZARR_CONFIG_MODULE", Path(__file__).with_name("bazarr-config.py"))


class BazarrConfigTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.config = Path(directory.name) / "config.yaml"

    def configure(self):
        subprocess.run([sys.executable, MODULE, self.config], check=True)
        return yaml.safe_load(self.config.read_text())

    def test_restart_preserves_providers_and_other_settings(self):
        original = {
            "general": {"enabled_providers": ["gestdown"], "movie_default_profile": 1,
                        "ignore_ass_subs": True, "upgrade_subs": True},
            "subsync": {"checker": {"blacklisted_providers": ["other"]}},
            "auth": {"type": "basic"},
            "opensubtitlescom": {"username": "fixture", "use_hash": True},
        }
        self.config.write_text(yaml.safe_dump(original))
        self.config.chmod(0o600)
        config = self.configure()
        inode = self.config.stat().st_ino
        self.assertEqual(self.configure(), config)
        self.assertEqual(self.config.stat().st_ino, inode)
        self.assertEqual(self.config.stat().st_mode & 0o777, 0o600)
        for key in ("auth", "opensubtitlescom"):
            self.assertEqual(config[key], original[key])
        for key in ("enabled_providers", "movie_default_profile"):
            self.assertEqual(config["general"][key], original["general"][key])
        general = config["general"]
        self.assertTrue(general["use_embedded_subs"])
        self.assertTrue(general["ignore_pgs_subs"])
        self.assertTrue(general["ignore_vobsub_subs"])
        self.assertFalse(general["ignore_ass_subs"])
        self.assertFalse(general["upgrade_subs"])
        self.assertEqual((general["minimum_score_movie"], general["minimum_score"]), (70, 90))
        sync = config["subsync"]
        self.assertEqual(sync["checker"]["blacklisted_providers"], ["other", "embeddedsubtitles"])
        for key in ("use_subsync", "use_subsync_movie_threshold", "use_subsync_threshold",
                    "force_audio", "use_original_language", "gss"):
            self.assertIs(sync[key], True, key)
        self.assertFalse(sync["no_fix_framerate"])
        self.assertEqual((sync["subsync_movie_threshold"], sync["subsync_threshold"]), (90, 90))
        self.assertEqual(sync["max_offset_seconds"], 60)
        self.assertEqual(sync["quality_max_offset_seconds"], 30)
        self.assertEqual(sync["quality_max_framerate_deviation"], 0.05)

    def test_missing_sections(self):
        self.config.write_text("{}")
        config = self.configure()
        self.assertTrue(config["general"]["ignore_pgs_subs"])
        self.assertEqual(config["subsync"]["checker"]["blacklisted_providers"], ["embeddedsubtitles"])


if __name__ == "__main__":
    unittest.main()
