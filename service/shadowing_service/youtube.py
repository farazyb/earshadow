"""Fetching a public YouTube video's audio with yt-dlp.

yt-dlp breaks whenever YouTube changes, so it is installed apart from the
service's pinned requirements and can be replaced in place: `update()` installs
the newest release into `TOOLS_DIR`, which `_command` puts ahead of the
installed copy.
"""
from __future__ import annotations

import os
import re
import subprocess
import sys
import time
from pathlib import Path
from urllib.parse import parse_qs, urlparse

MAX_SECONDS = 3 * 60 * 60
_HOSTS = {"youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com",
          "youtu.be", "www.youtu.be"}
_ID = re.compile(r"^[A-Za-z0-9_-]{11}$")


class FetchError(Exception):
    """A failure whose message is plain words the phone reads aloud."""


class Blocked(FetchError):
    """YouTube's robot check; it often passes on a second request."""


class NeedsUpdate(FetchError):
    """YouTube changed in a way the installed yt-dlp cannot follow."""


def tools_dir() -> Path:
    return Path(os.environ.get("TOOLS_DIR", "tools"))


def clean_url(url: str) -> str:
    """Returns the canonical watch link, or raises FetchError.

    Only YouTube hosts are accepted: the address comes from the network and is
    handed to a downloader, so it must never name another site or a local file.
    """
    parts = urlparse((url or "").strip())
    host = (parts.hostname or "").lower()
    if parts.scheme not in ("http", "https") or host not in _HOSTS:
        raise FetchError("That is not a YouTube link")
    if host.endswith("youtu.be"):
        video = parts.path.strip("/").split("/")[0]
    elif parts.path.startswith(("/shorts/", "/live/", "/embed/")):
        video = parts.path.split("/")[2] if parts.path.count("/") >= 2 else ""
    else:
        video = (parse_qs(parts.query).get("v") or [""])[0]
    if not _ID.match(video):
        raise FetchError("That YouTube link does not point to one video")
    return f"https://www.youtube.com/watch?v={video}"


def _command(*args: str) -> tuple[list[str], dict]:
    env = dict(os.environ, PYTHONIOENCODING="utf-8")
    tools = tools_dir()
    if tools.is_dir():
        env["PYTHONPATH"] = os.pathsep.join(
            [str(tools.resolve())] + ([env["PYTHONPATH"]] if env.get("PYTHONPATH") else []))
    return [sys.executable, "-m", "yt_dlp", *args], env


def explain(stderr: str) -> FetchError:
    """Turns yt-dlp's complaint into one plain sentence."""
    text = stderr.lower()
    table = [
        (("private video",), "That video is private"),
        (("members-only", "members only", "join this channel"),
         "That video is only for channel members"),
        (("confirm your age", "age-restricted", "age restricted"),
         "That video needs a signed-in adult account"),
        (("not available in your country", "blocked it in your country",
          "not made this video available"),
         "That video is not available in this country"),
        (("video unavailable", "is unavailable", "has been removed", "no longer available",
          "account associated with this video has been terminated"),
         "That video is not available any more"),
        (("live event will begin", "is live", "premieres in"),
         "That video is live or not published yet"),
        (("does not pass filter",),
         "That video is live or longer than three hours"),
        (("sign in to confirm you", "not a bot"),
         "YouTube asked the server to prove it is not a robot"),
        (("unable to extract", "nsig", "unsupported url", "http error 403",
          "no video formats", "requested format is not available"),
         "YouTube has changed and the downloader needs an update"),
        (("unable to download", "urlopen error", "timed out", "name or service"),
         "The server could not reach YouTube"),
    ]
    for needles, words in table:
        if any(n in text for n in needles):
            kind = (NeedsUpdate if "needs an update" in words
                    else Blocked if "not a robot" in words else FetchError)
            return kind(words)
    return FetchError("YouTube would not give the audio of that video")


def fetch(url: str, folder: Path, pause: float = 5) -> tuple[Path, str]:
    """Downloads the best audio of one video into `folder`; returns file and title.

    The robot check answers the same video differently from one request to the
    next, so it is asked for up to three times before the learner is told.
    """
    for attempt in range(3):
        try:
            return _fetch_once(url, folder)
        except Blocked:
            if attempt == 2:
                raise
            time.sleep(pause)
    raise AssertionError("unreachable")


def _fetch_once(url: str, folder: Path) -> tuple[Path, str]:
    link = clean_url(url)
    folder.mkdir(parents=True, exist_ok=True)
    cmd, env = _command(
        "--no-playlist", "--no-simulate", "--no-warnings", "--no-progress",
        "--match-filter", f"duration<={MAX_SECONDS} & !is_live",
        "-f", "bestaudio/best", "-o", str(folder / "%(id)s.%(ext)s"),
        "--print", "title", "--print", "after_move:filepath", "--", link)
    try:
        done = subprocess.run(cmd, env=env, capture_output=True, text=True,
                              encoding="utf-8", errors="replace", timeout=30 * 60)
    except subprocess.TimeoutExpired:
        raise FetchError("YouTube took too long to answer") from None
    if done.returncode != 0:
        raise explain(done.stderr)
    lines = [line for line in done.stdout.splitlines() if line.strip()]
    if len(lines) < 2 or not Path(lines[-1]).is_file():
        # --match-filter skips a video with exit code 0 and says so on stdout.
        raise explain(done.stdout + done.stderr)
    return Path(lines[-1]), lines[-2].strip() or "YouTube video"


def update() -> str:
    """Installs the newest yt-dlp into TOOLS_DIR and returns its version."""
    tools = tools_dir()
    tools.mkdir(parents=True, exist_ok=True)
    done = subprocess.run(
        [sys.executable, "-m", "pip", "install", "--upgrade", "--quiet",
         "--target", str(tools), "yt-dlp"],
        capture_output=True, text=True, timeout=300)
    if done.returncode != 0:
        raise FetchError("The downloader could not be updated")
    return version()


def version() -> str:
    cmd, env = _command("--version")
    done = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=60)
    return done.stdout.strip() or "unknown"
