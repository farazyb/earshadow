"""Writes assets/voice/keywords.txt, the phrases the keyword spotter listens for.

Every phrase is the wake word followed by one command, so a command word said
inside a sentence does not trigger anything. Needs the sentencepiece package
and the model's bpe.model (shipped in the sherpa-onnx-kws-zipformer-gigaspeech
tarball, not bundled in the app).

    python tool/make_voice_keywords.py <path/to/bpe.model> [out-file]

The threshold and boost were tuned against recorded speech, see
docs/voice-commands.md. The command list must match VoiceCommand in
lib/voice/voice_command.dart; test/voice_command_test.dart checks that.
"""
import pathlib
import sys

import sentencepiece as spm

WAKE_WORD = "coach"
COMMANDS = ["repeat", "next", "back", "skip", "pause", "resume", "stop",
            "where am I", "how am I doing"]
THRESHOLD = 0.1
BOOST = 4.0
# "coach ... go back" in running speech scored as "coach back" at the full boost.
BOOST_OVERRIDES = {"back": 3.0}


def main() -> None:
    model = spm.SentencePieceProcessor(model_file=sys.argv[1])
    out = pathlib.Path(sys.argv[2] if len(sys.argv) > 2
                       else "assets/voice/keywords.txt")
    lines = []
    for command in COMMANDS:
        tokens = model.encode(f"{WAKE_WORD} {command}".upper(), out_type=str)
        name = f"{WAKE_WORD}_{command.lower().replace(' ', '_')}"
        lines.append(f"{' '.join(tokens)} :{BOOST_OVERRIDES.get(command, BOOST)} #{THRESHOLD} @{name}")
    out.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
