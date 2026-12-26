import os
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from contextlib import closing
from pathlib import Path

import yaml


MODULE = os.environ.get("BAZARR_CONFIG_MODULE", Path(__file__).with_name("bazarr-config.py"))


class BazarrConfigTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.config = Path(directory.name) / "config.yaml"
        self.db = self.config.with_name("bazarr.db")

    def configure(self):
        subprocess.run([sys.executable, MODULE, self.config], check=True)
        return yaml.safe_load(self.config.read_text())

    def test_invalid_config_never_logs_credentials_or_changes_files(self):
        self.check_invalid_config()
        self.check_invalid_config("--providers", self.db)

    def check_invalid_config(self, *args):
        marker = "synthetic-sensitive-value"
        for content, diagnostic in (
            (f"provider:\n  password: [{marker}, }}\n".encode(), "line 2, column "),
            (f"password: !{marker} value\n".encode(), "line 1, column "),
            (f"password: {marker}\n".encode() + b"\xff", "invalid configuration"),
            (f"- {marker}\n".encode(), "invalid configuration"),
            (f"password: !!int {marker}\n".encode(), "invalid configuration"),
            (f"password: !!bool {marker}\n".encode(), "invalid configuration"),
        ):
            with self.subTest(args=args, content=content):
                self.config.write_bytes(content)
                before = self.config.stat()
                result = subprocess.run(
                    [sys.executable, MODULE, self.config, *args], capture_output=True, text=True
                )
                self.assertEqual(result.returncode, 1)
                self.assertEqual(result.stdout, "")
                self.assertNotIn(marker, result.stderr)
                self.assertNotIn("Traceback", result.stderr)
                self.assertRegex(
                    result.stderr, r"^bazarr-config: invalid configuration( at line \d+, column \d+)?\n$"
                )
                self.assertIn(diagnostic, result.stderr)
                self.assertEqual(self.config.read_bytes(), content)
                self.assertEqual(self.config.stat().st_ino, before.st_ino)
                self.assertEqual(list(self.config.parent.iterdir()), [self.config])

    def configure_providers(self):
        env = dict(
            os.environ, RADARR_APIKEY="fixture-r", SONARR_APIKEY="fixture-s",
            OPENSUBTITLESCOM_USERNAME="fixture", OPENSUBTITLESCOM_PASSWORD="fixture-p",
            SUBDL_API_KEY="", ADDIC7ED_USERNAME="", ADDIC7ED_PASSWORD="",
        )
        result = subprocess.run(
            [sys.executable, MODULE, self.config, "--providers", self.db],
            env=env, check=True, capture_output=True,
        )
        self.assertEqual((result.stdout, result.stderr), (b"", b""))

    def test_provider_pass_preserves_policy_and_syncs_credentials(self):
        self.config.write_text("{}")
        self.config.chmod(0o600)
        policy = self.configure()
        self.configure_providers()
        self.assertFalse(self.db.exists())
        config = yaml.safe_load(self.config.read_text())
        self.assertEqual(config["subsync"], policy["subsync"])
        self.assertEqual(config["opensubtitlescom"]["password"], "fixture-p")
        self.assertEqual(config["radarr"]["apikey"], "fixture-r")
        self.assertEqual(config["sonarr"]["apikey"], "fixture-s")
        self.assertEqual(
            config["general"]["enabled_providers"], ["embeddedsubtitles", "gestdown", "opensubtitlescom"]
        )
        self.assertEqual(self.config.stat().st_mode & 0o777, 0o600)

    def test_provider_pass_updates_existing_database_on_restart(self):
        self.config.write_text("{}")
        with closing(sqlite3.connect(self.db)) as db:
            db.executescript("""
                CREATE TABLE table_languages_profiles (
                    profileId INTEGER PRIMARY KEY, cutoff, originalFormat, items,
                    name, mustContain, mustNotContain, tag);
                CREATE TABLE table_settings_languages (code2, enabled);
                INSERT INTO table_settings_languages VALUES ('en', 0);
                CREATE TABLE table_movies (profileId);
                INSERT INTO table_movies VALUES (NULL);
                CREATE TABLE table_shows (profileId);
                INSERT INTO table_shows VALUES (2);
            """)
            self.configure_providers()
            db.execute("UPDATE table_languages_profiles SET name = 'fixture'")
            db.commit()
            self.configure_providers()
            profiles = db.execute("SELECT profileId, name FROM table_languages_profiles")
            self.assertEqual(profiles.fetchall(), [(1, "English")])
            self.assertEqual(db.execute("SELECT enabled FROM table_settings_languages").fetchone(), (1,))
            self.assertEqual(db.execute("SELECT profileId FROM table_movies").fetchone(), (1,))
            self.assertEqual(db.execute("SELECT profileId FROM table_shows").fetchone(), (2,))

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
