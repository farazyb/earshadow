"""Pack manifest writing and the validator that mirrors the app's parser.

The rules are those of docs/pack-format.md (format screenless-shadowing-pack/1)
and lib/pack/pack.dart; the app silently drops a pack that fails them, so the
service refuses to publish one.
"""
from __future__ import annotations

import re

FORMAT = "screenless-shadowing-pack/1"


class PackError(ValueError):
    pass


def slug(text: str) -> str:
    s = re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")
    return s[:48] or "pack"


def validate_manifest(m: dict) -> None:
    if m.get("format") != FORMAT:
        raise PackError(f"format must be {FORMAT}")
    for key in ("id", "title", "language", "license"):
        if not isinstance(m.get(key), str) or not m[key].strip():
            raise PackError(f"{key} must be a non-empty string")
    sentences = m.get("sentences")
    if not isinstance(sentences, list) or not sentences:
        raise PackError("sentences must be a non-empty list")
    seen = set()
    for s in sentences:
        sid = s.get("id")
        if not sid or sid in seen:
            raise PackError(f"sentence id missing or repeated: {sid!r}")
        seen.add(sid)
        audio = s.get("audio", "")
        if not audio or audio.startswith("/") or ".." in audio.split("/"):
            raise PackError(f"{sid}: bad audio path {audio!r}")
        duration = s.get("durationMs")
        if not isinstance(duration, int) or duration <= 0:
            raise PackError(f"{sid}: durationMs must be a positive integer")
        previous_end = 0
        for w in s.get("words", []):
            if w["startMs"] < previous_end or w["endMs"] < w["startMs"]:
                raise PackError(f"{sid}: word times out of order at {w['text']!r}")
            if w["endMs"] > duration:
                raise PackError(f"{sid}: word ends after the clip")
            previous_end = w["endMs"]
