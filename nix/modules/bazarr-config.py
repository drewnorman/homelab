"""Apply Bazarr subtitle policy or provision providers when Arr credentials are available."""

import argparse
import json
import os
import sqlite3
import stat
import sys
import tempfile
from contextlib import closing
from copy import deepcopy
from pathlib import Path

import yaml


def load_config(path):
    # PyYAML errors can include entire source lines, tags and scalar values.
    try:
        config = yaml.safe_load(path.read_text(encoding="utf-8"))
    except yaml.YAMLError as error:
        mark = getattr(error, "problem_mark", None)
        location = f" at line {mark.line + 1}, column {mark.column + 1}" if mark else ""
        sys.exit(f"bazarr-config: invalid configuration{location}")
    except OSError:
        sys.exit("bazarr-config: cannot read configuration")
    except Exception:
        # Scalar constructors also raise native exceptions containing the input,
        # e.g. KeyError for a malformed explicitly tagged boolean.
        sys.exit("bazarr-config: invalid configuration")
    if config is None:
        return {}
    if not isinstance(config, dict):
        sys.exit("bazarr-config: invalid configuration")
    return config


def configure_subtitles(config):
    config.setdefault("general", {}).update({
        "use_embedded_subs": True,
        "ignore_pgs_subs": True,
        "ignore_vobsub_subs": True,
        "ignore_ass_subs": False,
        "minimum_score_movie": 70,
        "minimum_score": 90,
        "upgrade_subs": False,
    })

    # Bazarr applies the sync thresholds inclusively, after download scoring.
    subsync = config.setdefault("subsync", {})
    subsync.update({
        "use_subsync": True,
        "use_subsync_movie_threshold": True,
        "subsync_movie_threshold": 90,
        "use_subsync_threshold": True,
        "subsync_threshold": 90,
        "force_audio": True,
        "use_original_language": True,
        "no_fix_framerate": False,
        "gss": True,
        "max_offset_seconds": 60,
        "quality_max_offset_seconds": 30,
        "quality_max_framerate_deviation": 0.05,
    })
    excluded = subsync.setdefault("checker", {}).setdefault("blacklisted_providers", [])
    if "embeddedsubtitles" not in excluded:
        excluded.append("embeddedsubtitles")


def configure_providers(config):
    general = config.setdefault("general", {})
    enabled_providers = ["embeddedsubtitles", "gestdown"]
    if all((
        os.environ["OPENSUBTITLESCOM_USERNAME"],
        os.environ["OPENSUBTITLESCOM_PASSWORD"],
    )):
        enabled_providers.append("opensubtitlescom")
    if os.environ["SUBDL_API_KEY"]:
        enabled_providers.append("subdl")
    if all((
        os.environ["ADDIC7ED_USERNAME"],
        os.environ["ADDIC7ED_PASSWORD"],
    )):
        enabled_providers.append("addic7ed")

    general.update({
        "enabled_providers": enabled_providers,
        "movie_default_enabled": True,
        "movie_default_profile": 1,
        "serie_default_enabled": True,
        "serie_default_profile": 1,
        "use_radarr": True,
        "use_sonarr": True,
    })

    radarr = config.setdefault("radarr", {})
    radarr.update({
        "apikey": os.environ["RADARR_APIKEY"],
        "base_url": "/",
        "ip": "127.0.0.1",
        "port": 7878,
        "ssl": False,
    })

    sonarr = config.setdefault("sonarr", {})
    sonarr.update({
        "apikey": os.environ["SONARR_APIKEY"],
        "base_url": "/",
        "ip": "127.0.0.1",
        "port": 8989,
        "ssl": False,
    })

    config.setdefault("podnapisi", {})["verify_ssl"] = True
    config.setdefault("embeddedsubtitles", {}).update({
        "fallback_lang": "en",
        "included_codecs": [],
        "timeout": 600,
    })
    config.setdefault("opensubtitlescom", {}).update({
        "username": os.environ["OPENSUBTITLESCOM_USERNAME"],
        "password": os.environ["OPENSUBTITLESCOM_PASSWORD"],
        "use_hash": True,
        "include_ai_translated": False,
    })
    config.setdefault("subdl", {}).update({
        "api_key": os.environ["SUBDL_API_KEY"],
    })
    config.setdefault("addic7ed", {}).update({
        "username": os.environ["ADDIC7ED_USERNAME"],
        "password": os.environ["ADDIC7ED_PASSWORD"],
        "cookies": "",
        "user_agent": "",
        "vip": False,
    })


def configure_profiles(db_path):
    if db_path.exists():
        profile_items = json.dumps([{
            "id": 1,
            "language": "en",
            "forced": "False",
            "hi": "False",
            "audio_exclude": "False",
        }])
        with closing(sqlite3.connect(db_path)) as con, con:
            con.execute(
                """
                insert into table_languages_profiles
                  (profileId, cutoff, originalFormat, items, name, mustContain, mustNotContain, tag)
                values (?, ?, ?, ?, ?, ?, ?, ?)
                on conflict(profileId) do update set
                  cutoff = excluded.cutoff,
                  originalFormat = excluded.originalFormat,
                  items = excluded.items,
                  name = excluded.name,
                  mustContain = excluded.mustContain,
                  mustNotContain = excluded.mustNotContain,
                  tag = excluded.tag
                """,
                (1, None, None, profile_items, "English", "[]", "[]", None),
            )
            con.execute("update table_settings_languages set enabled = 1 where code2 = 'en'")
            con.execute("update table_shows set profileId = 1 where profileId is null")
            con.execute("update table_movies set profileId = 1 where profileId is null")


def save_config(config_path, config):
    # Never leave a truncated file containing only part of the provider configuration.
    with tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir=config_path.parent, delete=False
    ) as temp:
        try:
            yaml.safe_dump(config, temp, sort_keys=False)
            temp.flush()
            os.fchmod(temp.fileno(), stat.S_IMODE(config_path.stat().st_mode))
            os.replace(temp.name, config_path)
        finally:
            Path(temp.name).unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("config", type=Path)
    parser.add_argument(
        "--providers", type=Path, metavar="DB",
        help="synchronize providers and language profiles instead of subtitle policy",
    )
    args = parser.parse_args()
    original = load_config(args.config)
    config = deepcopy(original)
    if args.providers is None:
        configure_subtitles(config)
    else:
        configure_providers(config)
    if config != original:
        save_config(args.config, config)
    if args.providers is not None:
        configure_profiles(args.providers)


if __name__ == "__main__":
    main()
