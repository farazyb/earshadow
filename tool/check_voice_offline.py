"""Replays the recorded speech through the app's own keyword model, offline.

    python tool/check_voice_offline.py <speech-dir>

<speech-dir> holds the WAV files made by tool/make_voice_speech.ps1. The check
loads the model and keyword file bundled in assets/voice/ and plays each file
after one second of silence at three volumes, then reports:

  - commands: "Coach <command>" recordings matched exactly once as that command;
  - sentence hits: matches in speech that has command words but no wake word,
    or the wake word inside a sentence, with how far into the speech each came;
  - gated: how many of those hits UtteranceGate (lib/audio/utterance_gate.dart)
    rejects, using the same pause rule and limits.

Needs numpy and sherpa-onnx (pip install numpy sherpa-onnx).
"""
import glob
import pathlib
import sys
import wave

import numpy as np
import sherpa_onnx

ASSETS = pathlib.Path(__file__).resolve().parent.parent / "assets" / "voice"
GAINS = (0.25, 0.4, 1.0)
WINDOW = 1600  # 100 ms at 16 kHz
PAUSE_WINDOWS = 3
QUIET_PEAK = 0.03
SHORT_LIMIT = 1.5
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
    with wave.open(path) as w:
        pcm = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16)
    return pcm.astype(np.float32) / 32768 * gain


def hits(ks, x):
    """Every match as (keyword, seconds since the speech it sits in began)."""
    stream = ks.create_stream()
    out, quiet, start = [], PAUSE_WINDOWS, 0
    for i in range(0, len(x), WINDOW):
        chunk = x[i:i + WINDOW]
        if np.abs(chunk).max() < QUIET_PEAK:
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


def main():
    speech = sys.argv[1]
    ks = spotter()
    silence = np.zeros(16000, np.float32)
    commands = right = 0
    sentence_hits = []
    for path in sorted(glob.glob(f"{speech}/*.wav")):
        name = pathlib.Path(path).name
        for gain in GAINS:
            x = np.concatenate([silence, load(path, gain), silence])
            found = hits(ks, x)
            if name.startswith("coach_"):
                commands += 1
                want = "coach_" + name.split("__")[0][len("coach_"):]
                right += [k for k, _ in found] == [want]
            else:
                sentence_hits += [(name, gain, k, t) for k, t in found]
    gated = [h for h in sentence_hits
             if h[3] > (LONG_LIMIT if h[2] in LONG_COMMANDS else SHORT_LIMIT)]
    print(f"commands: {right} of {commands} matched exactly once as said")
    for name, gain, k, t in sentence_hits:
        print(f"sentence hit: {name} gain {gain} -> {k} at {t:.1f} s")
    print(f"sentence hits: {len(sentence_hits)}, gated: {len(gated)}")


if __name__ == "__main__":
    main()
