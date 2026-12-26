"""Writes the app's tones into assets/tones/.

    python tool/make_tones.py

your_turn.wav is one note, saying that the learner is now recorded. heard.wav
rises and not_heard.wav falls and sits lower, and the two answer a spoken
command, told apart without looking. Needs only Python.
"""
import math
import pathlib
import struct
import wave

RATE = 24000
ASSETS = pathlib.Path(__file__).resolve().parent.parent / "assets" / "tones"
TONES = {
    "your_turn": ((660,), 0.16),
    "heard": ((784, 1175), 0.10),
    "not_heard": ((392, 294), 0.13),
}
FADE = 0.012
LOUDNESS = 0.25


def samples(frequencies, seconds):
    for frequency in frequencies:
        for i in range(int(seconds * RATE)):
            t = i / RATE
            # Faded in and out, or each note starts and ends with a click.
            envelope = min(1.0, min(t, seconds - t) / FADE)
            yield math.sin(2 * math.pi * frequency * t) * envelope * LOUDNESS


def main():
    ASSETS.mkdir(parents=True, exist_ok=True)
    for name, (frequencies, seconds) in TONES.items():
        with wave.open(str(ASSETS / f"{name}.wav"), "wb") as w:
            w.setparams((1, 2, RATE, 0, "NONE", ""))
            w.writeframes(b"".join(
                struct.pack("<h", int(v * 32767))
                for v in samples(frequencies, seconds)))


if __name__ == "__main__":
    main()
