"""Replays recorded speech through the app's own keyword model, offline.

    python tool/check_voice_offline.py <speech-dir> [<clips-dir> ...]

<speech-dir> holds the WAV files made by tool/make_voice_speech.ps1. Each
<clips-dir> is a folder of audio clips with no wake word in them, such as a
pack's clips (assets/packs/gettysburg/clips, mp3): they are decoded with ffmpeg
and every match in them counts as a false trigger. The check loads the model and
keyword file bundled in assets/voice/ and plays each file after one second of
silence at three volumes, then reports:

  - commands: "Coach <command>" recordings matched exactly once as that command
    and let through by the gate, and how many more the gate turns away;
  - sentence hits: matches in speech without the wake word, or with the wake word
    inside a sentence, with how far into the speech each came;
  - gated: how many of those hits UtteranceGate (lib/audio/utterance_gate.dart)
    rejects. The pause rule, the room-relative quiet level and the limits are
    ported from it; keep the constants below in step with that file.

Needs numpy, sherpa-onnx (pip install numpy sherpa-onnx) and, for non-WAV clips,
ffmpeg on PATH.
"""
import collections
import glob
import pathlib
import subprocess
import sys
import wave

import numpy as np
import sherpa_onnx

ASSETS = pathlib.Path(__file__).resolve().parent.parent / "assets" / "voice"
GAINS = (0.25, 0.4, 1.0)
WINDOW = 1600  # 100 ms at 16 kHz
PAUSE_WINDOWS = 3
LEVEL_WINDOWS = 50
QUIET_FACTOR = 2.0
STARTUP_WINDOWS = 20
STARTUP_QUIET_PEAK = 0.03
QUIET_FLOOR = 0.01
BACK_LIMIT = 1.5
SHORT_LIMIT = 2.0
LONG_LIMIT = 2.5
LONG_COMMANDS = {"coach_where_am_i", "coach_how_am_i_doing"}


def spotter():
    suffix = "chunk-16-left-64"
    return sherpa_onnx.KeywordSpotter(
        tokens=str(ASSETS / "tokens.txt"),
        encoder=str(ASSETS / f"encoder-epoch-12-avg-2-{suffix}.int8.onnx"),
        decoder=str(ASSETS / f"decoder-epoch-12-avg-2-{suffix}.onnx"),
        joiner=str(ASSETS / f"joiner-epoch-12-avg-2-{suffix}.int8.onnx"),
        num_threads=2,
        keywords_file=str(ASSETS / "keywords.txt"),
        keywords_score=1.0,
        keywords_threshold=0.25,
    )


def load(path, gain):
    if path.lower().endswith(".wav"):
        with wave.open(path) as w:
            pcm = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16)
    else:
        raw = subprocess.run(
            ["ffmpeg", "-v", "error", "-i", path, "-f", "s16le", "-ac", "1",
             "-ar", "16000", "-"],
            capture_output=True, check=True).stdout
        pcm = np.frombuffer(raw, dtype=np.int16)
    return pcm.astype(np.float32) / 32768 * gain


def hits(ks, x):
    """Every match as (keyword, seconds since the speech it sits in began)."""
    stream = ks.create_stream()
    out, quiet, start = [], PAUSE_WINDOWS, 0
    recent = collections.deque(maxlen=LEVEL_WINDOWS)
    for i in range(0, len(x), WINDOW):
        chunk = x[i:i + WINDOW]
        peak = np.abs(chunk).max()
        recent.append(peak)
        if len(recent) < STARTUP_WINDOWS:
            quiet_below = STARTUP_QUIET_PEAK
        else:
            quiet_below = max(QUIET_FLOOR, QUIET_FACTOR * min(recent))
        if peak < quiet_below:
            quiet += 1
        else:
            if quiet >= PAUSE_WINDOWS:
                start = i
            quiet = 0
        stream.accept_waveform(16000, chunk)
        while ks.is_ready(stream):
            ks.decode_stream(stream)
            keyword = ks.get_result(stream)
            if keyword:
                out.append((keyword, (i + len(chunk) - start) / 16000))
                stream = ks.create_stream()
                break
    return out


def allowed(keyword, seconds):
    """Whether the app's gate would act on a match this far into its speech."""
    if keyword in LONG_COMMANDS:
        return seconds <= LONG_LIMIT
    return seconds <= (BACK_LIMIT if keyword == "coach_back" else SHORT_LIMIT)


def main():
    speech = sys.argv[1]
    ks = spotter()
    silence = np.zeros(16000, np.float32)
    commands = right = rejected = 0
    sentence_hits = []
    clips = [p for d in sys.argv[2:] for p in sorted(glob.glob(f"{d}/*.*"))
             if not p.endswith(".json")]
    for path in sorted(glob.glob(f"{speech}/*.wav")) + clips:
        name = pathlib.Path(path).name
        for gain in GAINS:
            x = np.concatenate([silence, load(path, gain), silence])
            found = hits(ks, x)
            if name.startswith("coach_"):
                commands += 1
                want = "coach_" + name.split("__")[0][len("coach_"):]
                once = [k for k, _ in found] == [want]
                turned_away = once and not allowed(*found[0])
                rejected += turned_away
                right += once and not turned_away
            else:
                sentence_hits += [(name, gain, k, t) for k, t in found]
    gated = [h for h in sentence_hits if not allowed(h[2], h[3])]
    print(f"commands: {right} of {commands} matched exactly once as said "
          f"and let through by the gate; {rejected} more turned away")
    for name, gain, k, t in sentence_hits:
        print(f"sentence hit: {name} gain {gain} -> {k} at {t:.1f} s")
    print(f"pack clips played: {len(clips)}")
    print(f"sentence hits: {len(sentence_hits)}, gated: {len(gated)}")


if __name__ == "__main__":
    main()
