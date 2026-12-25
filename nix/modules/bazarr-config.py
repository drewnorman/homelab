"""Apply subtitle policy as the Bazarr user, independently of credential provisioning."""

import os
import stat
import sys
import tempfile
from copy import deepcopy
from pathlib import Path

import yaml


config_path = Path(sys.argv[1])
original = yaml.safe_load(config_path.read_text(encoding="utf-8")) or {}
config = deepcopy(original)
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

# Never leave a truncated file containing only part of the provider configuration.
if config != original:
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
