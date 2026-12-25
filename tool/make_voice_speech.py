"""Makes the recorded speech for the voice proof where Windows voices are not to be had.

    python tool/make_voice_speech.py <output-dir> <voice.onnx> <voice.onnx>

The same phrases as tool/make_voice_speech.ps1, read from that script but with
no comma after "Coach", spoken by two Piper voices at three speaking rates, as
16 kHz mono WAV named <phrase>__<speaker>_r<rate>.wav. Needs
`pip install piper-tts`, ffmpeg on PATH and the voice files with their .json
beside them, for example en_US-amy-medium and en_US-lessac-medium from
https://huggingface.co/rhasspy/piper-voices.

The keyword boosts were tuned on the Windows voices, so results with these
voices are a stand-in for them, not a repeat.
"""
import pathlib
import re
import subprocess
import sys
import tempfile
import wave

from piper import PiperVoice, SynthesisConfig

# Phoneme length for each .ps1 rate. Quicker than the Windows voices sound, and
# without the comma, because at Piper's own pace the app's spotter matched
# "Coach, stop" and its like about 1.4 s in, and the utterance gate (1.5 s,
# counted to the end of the recorder's chunk) turned them away.
RATES = {-1: 0.75, 0: 0.7, 2: 0.65}

# Silence before each clip, as the Windows voices have. The emulator loses the
# start of an injected clip: one voice whose clips began at once was never
# heard without it.
LEAD_MS = 200


def phrases() -> dict[str, str]:
    script = pathlib.Path(__file__).with_name("make_voice_speech.ps1").read_text()
    table = script[script.index("$phrases = @{"):script.index("\n}\n")]
    return dict(re.findall(r"'(\w+)'='([^']*)'", table))


def main() -> None:
    out = pathlib.Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    for model in sys.argv[2:]:
        voice = PiperVoice.load(model)
        speaker = pathlib.Path(model).stem.split("-")[1]
        for rate, length in RATES.items():
            for name, text in phrases().items():
                with tempfile.NamedTemporaryFile(suffix=".wav") as raw:
                    with wave.open(raw.name, "wb") as w:
                        voice.synthesize_wav(
                            text.replace("Coach,", "Coach"), w,
                            SynthesisConfig(length_scale=length))
                    subprocess.run(
                        ["ffmpeg", "-y", "-v", "error", "-i", raw.name,
                         "-af", f"adelay={LEAD_MS}",
                         "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le",
                         str(out / f"{name}__{speaker}_r{rate}.wav")],
                        check=True)


if __name__ == "__main__":
    main()
