"""Builds the signals tool/replay_voice.dart replays, from recorded phrases.

    python tool/make_replay_set.py <recordings> <set-dir> [--clips <pack-dir> ...]

<recordings> holds 16 kHz mono float32 arrays named <voice>__<kind>.npy:
full_<command> and fulb_<command> are two readings of "Coach, <command>",
cmd_<command> the command alone, wake is "Coach." alone and sent_<n> a
sentence without a command. Voices named l2<n> are accented; the rest are
American. The voices are Piper voices speaking English.

Each --clips folder is a sentence pack: every clip is replayed while its own
sentence is the one being practised, and must do nothing.

Each signal is a phrase inside 2.5 s of silence before and 2 s after, with a
microphone's hiss over all of it. Needs numpy, and ffmpeg for the clips.
"""
import argparse
import glob
import json
import os
import pathlib
import subprocess
import wave

import numpy as np

RATE = 16000
COMMANDS = ["repeat", "next", "back", "skip", "pause", "resume", "stop",
            "where_am_i", "how_am_i_doing"]
SPOKEN = 0.25
VERY_QUIET = 0.035
NOISE = 0.01
# The sentences recorded as sent_0 to sent_9.
SENTENCES = [
    "Good morning. How are you today?",
    "I would like a cup of coffee.",
    "Can you help me, please?",
    "My brother lives in a small house.",
    "What time does the train leave?",
    "She could not approach the coast in her old coat.",
    "Go to the next stop and come back.",
    "He told me to pause and repeat the question.",
    "The couch is too big for this room.",
    "We can skip the last part and resume tomorrow.",
]


def silence(seconds):
    return np.zeros(int(seconds * RATE), np.float32)


def signal(speech, gain=SPOKEN, noise=0.0):
    x = np.concatenate([silence(2.5), speech * gain, silence(2.0)])
    x = x + np.random.default_rng(0).normal(0, 0.0006, len(x))
    if noise:
        x = x + np.random.default_rng(1).normal(0, noise, len(x))
    return x.astype(np.float32)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("recordings")
    parser.add_argument("out")
    parser.add_argument("--clips", nargs="*", default=[])
    args = parser.parse_args()
    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    voices = sorted({os.path.basename(f).split("__")[0]
                     for f in glob.glob(f"{args.recordings}/*.npy")})
    accented = [v for v in voices if v.startswith("l2")]
    index = []

    def load(voice, kind):
        return np.load(f"{args.recordings}/{voice}__{kind}.npy")

    def add(group, name, x, command=None, sentence=None):
        file = f"{group}__{name}.wav".replace(" ", "-")
        with wave.open(str(out / file), "wb") as w:
            w.setparams((1, 2, RATE, 0, "NONE", ""))
            w.writeframes((np.clip(x, -1, 1) * 32767).astype(np.int16).tobytes())
        index.append({"file": file, "group": group, "command": command,
                      "sentence": sentence})

    for voice in voices:
        for command in COMMANDS:
            name = f"{voice}_{command}"
            second = load(voice, f"fulb_{command}")
            if voice not in accented:
                add("american", name, signal(second), command)
                continue
            add("clear", name, signal(second), command)
            add("quiet", name, signal(second, gain=VERY_QUIET), command)
            add("noisy", name, signal(second, noise=NOISE), command)
            for label, gap in (("pause-0.4s", 0.4), ("pause-1.2s", 1.2)):
                split = np.concatenate(
                    [load(voice, "wake"), silence(gap), load(voice, f"cmd_{command}")])
                add(label, name, signal(split), command)
        for path in sorted(glob.glob(f"{args.recordings}/{voice}__sent_*.npy")):
            stem = pathlib.Path(path).stem
            x = signal(np.load(path))
            # Once as unrelated talk, once as the learner's try at it.
            add("sentences", stem, x)
            add("sentences-practised", stem, x,
                sentence=SENTENCES[int(stem.rsplit("_", 1)[1])])

    for pack in args.clips:
        manifest = json.loads((pathlib.Path(pack) / "manifest.json").read_text())
        for sentence in manifest["sentences"]:
            clip = pathlib.Path(pack) / sentence["audio"]
            raw = subprocess.run(
                ["ffmpeg", "-v", "error", "-i", str(clip), "-f", "f32le", "-ac",
                 "1", "-ar", str(RATE), "-"], capture_output=True, check=True).stdout
            speech = np.frombuffer(raw, np.float32)
            speech = speech / max(np.abs(speech).max(), 1e-9)
            add(f"clips-{manifest['id']}", sentence["id"], signal(speech),
                sentence=sentence["text"])

    (out / "index.json").write_text(json.dumps(index, indent=1))
    print(f"{len(index)} signals from {len(voices)} voices in {out}")


if __name__ == "__main__":
    main()
