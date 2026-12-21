"""Builds assets/packs/gettysburg from a public-domain LibriVox reading.

Source: LibriVox, "The Gettysburg Address", read by Shurtagal, dedicated to the
public domain (https://archive.org/details/gettysburg_shurtagal_librivox). The
text is Abraham Lincoln's address of 1863.

Needs ffmpeg and ffprobe on PATH and the faster-whisper package. Word times
come from faster-whisper's word timestamps, so they are approximate.

    python tool/make_sample_pack.py <recording.mp3> [out-dir]
"""
import json
import pathlib
import subprocess
import sys

from faster_whisper import WhisperModel

SOURCE_URL = "https://archive.org/details/gettysburg_shurtagal_librivox"
LEAD_S = 0.15  # silence kept before the first word of a clip
TAIL_S = 0.30  # silence kept after the last word
MAX_SENTENCE_S = 12.0  # longer sentences are too long to shadow in one go
ADDRESS_STARTS_WITH = "Four"  # the reader announces the title before this


def clip_length_ms(path: pathlib.Path) -> int:
    out = subprocess.check_output(
        ["ffprobe", "-v", "error", "-show_entries", "format=duration",
         "-of", "csv=p=0", str(path)], text=True)
    return round(float(out) * 1000)


def main() -> None:
    recording = pathlib.Path(sys.argv[1])
    out = pathlib.Path(sys.argv[2] if len(sys.argv) > 2
                       else "assets/packs/gettysburg")
    (out / "clips").mkdir(parents=True, exist_ok=True)

    model = WhisperModel("small.en", device="cpu", compute_type="int8")
    segments, _ = model.transcribe(str(recording), word_timestamps=True,
                                   language="en")
    words = [w for seg in segments for w in seg.words]
    first = next(i for i, w in enumerate(words)
                 if w.word.strip() == ADDRESS_STARTS_WITH)
    words = words[first:]

    sentences, current = [], []
    for w in words:
        current.append(w)
        if w.word.strip().endswith((".", "?", "!")):
            sentences.append(current)
            current = []
    if current:
        sentences.append(current)

    manifest_sentences = []
    for pos, ws in enumerate(sentences):
        if ws[-1].end - ws[0].start > MAX_SENTENCE_S:
            continue
        i = len(manifest_sentences) + 1
        previous_end = sentences[pos - 1][-1].end if pos else 0.0
        following_start = (sentences[pos + 1][0].start
                           if pos + 1 < len(sentences) else 1e9)
        start = max(ws[0].start - LEAD_S, (previous_end + ws[0].start) / 2)
        end = min(ws[-1].end + TAIL_S, (ws[-1].end + following_start) / 2)
        name = f"clips/{i:03d}.mp3"
        clip = out / name
        subprocess.check_call(
            ["ffmpeg", "-y", "-v", "error", "-ss", f"{start:.3f}", "-to",
             f"{end:.3f}", "-i", str(recording), "-ac", "1", "-c:a",
             "libmp3lame", "-b:a", "64k", str(clip)])
        duration = clip_length_ms(clip)
        timed = []
        for k, w in enumerate(ws):
            s = max(0, round((w.start - start) * 1000))
            e = round((w.end - start) * 1000)
            if k:
                s = max(s, timed[-1]["endMs"])
            e = min(max(e, s), duration)
            timed.append({"text": w.word.strip(), "startMs": min(s, duration),
                          "endMs": e})
        manifest_sentences.append({
            "id": f"s{i:03d}",
            "text": " ".join(w["text"] for w in timed),
            "audio": name,
            "durationMs": duration,
            "words": timed,
        })

    manifest = {
        "format": "screenless-shadowing-pack/1",
        "id": "gettysburg-sample",
        "title": "Gettysburg Address, sample",
        "language": "en",
        "license": "Public domain: text by Abraham Lincoln, 1863; reading by "
                   f"Shurtagal for LibriVox, {SOURCE_URL}",
        "sentences": manifest_sentences,
    }
    (out / "manifest.json").write_text(
        json.dumps(manifest, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8")


if __name__ == "__main__":
    main()
