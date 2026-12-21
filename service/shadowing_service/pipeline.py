"""Recording in, pack folder out."""
from __future__ import annotations

import hashlib
import json
import shutil
import tempfile
from pathlib import Path
from typing import Callable

from . import media
from .pack import FORMAT, PackError, slug, validate_manifest
from .segmenter import segment
from .transcribe import Transcript

Progress = Callable[[str], None]


def file_digest(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def build_pack(
    source: Path,
    packs_dir: Path,
    *,
    title: str,
    license: str,
    transcribe: Callable[[Path], Transcript],
    language: str = "en",
    progress: Progress = lambda _: None,
) -> Path:
    """Strips the picture, transcribes, cuts clips and writes the pack.

    The pack is built in a scratch folder and moved into place whole, so the
    phone never lists a half-written pack. The id is the title plus a digest
    of the recording, so processing the same file twice replaces one pack.
    """
    if not media.has_audio(source):
        raise PackError("the file has no audio track")
    packs_dir.mkdir(parents=True, exist_ok=True)
    pack_id = f"{slug(title)}-{file_digest(source)[:8]}"
    with tempfile.TemporaryDirectory(dir=packs_dir.parent) as scratch_name:
        scratch = Path(scratch_name)
        wav = scratch / "speech.wav"
        progress("Removing the picture")
        media.extract_speech_wav(source, wav)
        progress("Transcribing")
        transcript = transcribe(wav)
        if not transcript.words:
            raise PackError("no speech found in the recording")
        progress("Cutting sentences")
        clips = segment(transcript.words, transcript.speech, transcript.duration)
        out = scratch / "pack"
        (out / "clips").mkdir(parents=True)
        sentences = []
        for i, clip in enumerate(clips, 1):
            name = f"clips/{i:03d}.mp3"
            media.cut_clip(wav, clip.start, clip.end, out / name)
            # Not ffprobe: its duration for an MP3 varies by ffmpeg version by
            # about 90 ms (encoder delay), while the cut length is exact.
            length_ms = round(clip.length * 1000)
            words, floor = [], 0
            for w in clip.words:
                s = max(floor, round((w.start - clip.start) * 1000))
                e = min(max(s, round((w.end - clip.start) * 1000)), length_ms)
                s = min(s, e)
                words.append({"text": w.text, "startMs": s, "endMs": e})
                floor = e
            sentences.append({
                "id": f"s{i:03d}",
                "text": " ".join(w.text for w in clip.words),
                "audio": name,
                "durationMs": length_ms,
                "words": words,
            })
        manifest = {
            "format": FORMAT, "id": pack_id, "title": title,
            "language": language, "license": license, "sentences": sentences,
        }
        validate_manifest(manifest)
        (out / "manifest.json").write_text(
            json.dumps(manifest, indent=2, ensure_ascii=False), encoding="utf-8")
        final = packs_dir / pack_id
        if final.exists():
            shutil.rmtree(final)
        shutil.move(str(out), str(final))
    progress("Done")
    return final
