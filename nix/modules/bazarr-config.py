"""Apply subtitle policy as the Bazarr user, independently of credential provisioning."""

import os
import stat
import sys
import tempfile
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


config_path = Path(sys.argv[1])
original = load_config(config_path)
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
