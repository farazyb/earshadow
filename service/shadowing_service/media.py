"""ffmpeg and ffprobe calls."""
from __future__ import annotations

import subprocess
from pathlib import Path


def _run(args: list[str]) -> None:
    subprocess.run(args, check=True, capture_output=True, text=True)


def duration_s(path: Path) -> float:
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-show_entries", "format=duration",
         "-of", "csv=p=0", str(path)],
        check=True, capture_output=True, text=True).stdout
    return float(out)


def has_audio(path: Path) -> bool:
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "a", "-show_entries",
         "stream=index", "-of", "csv=p=0", str(path)],
        capture_output=True, text=True).stdout
    return bool(out.strip())


def extract_speech_wav(source: Path, wav: Path) -> None:
    """Drops the picture and decodes to 16 kHz mono, which whisper and VAD read."""
    _run(["ffmpeg", "-y", "-v", "error", "-i", str(source), "-vn", "-ac", "1",
          "-ar", "16000", "-c:a", "pcm_s16le", str(wav)])


def cut_clip(wav: Path, start: float, end: float, out: Path) -> None:
    """Cuts one clip as 64 kbit/s mono MP3, the format the sample pack uses."""
    _run(["ffmpeg", "-y", "-v", "error", "-ss", f"{start:.3f}", "-to",
          f"{end:.3f}", "-i", str(wav), "-ac", "1", "-c:a", "libmp3lame",
          "-b:a", "64k", str(out)])
