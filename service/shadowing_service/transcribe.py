"""faster-whisper word timings and Silero VAD speech intervals."""
from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

from .segmenter import Word


@dataclass
class Transcript:
    words: list[Word]
    speech: list[tuple[float, float]]
    duration: float
    language: str


class Transcriber:
    """Loads the model once; the GPU handles one recording at a time."""

    def __init__(self) -> None:
        self._model = None
        self.device = os.environ.get("WHISPER_DEVICE", "auto")
        self.model_name = os.environ.get("WHISPER_MODEL", "small.en")

    def _load(self):
        if self._model is None:
            from faster_whisper import WhisperModel

            compute = "float16" if self.device in ("cuda", "auto") else "int8"
            self._model = WhisperModel(
                self.model_name, device=self.device, compute_type=compute,
                download_root=os.environ.get("WHISPER_CACHE"))
        return self._model

    def transcribe(self, wav: Path, language: str = "en") -> Transcript:
        from faster_whisper.audio import decode_audio
        from faster_whisper.vad import VadOptions, get_speech_timestamps

        audio = decode_audio(str(wav), sampling_rate=16000)
        vad = get_speech_timestamps(
            audio, VadOptions(min_silence_duration_ms=100, speech_pad_ms=0))
        speech = [(v["start"] / 16000, v["end"] / 16000) for v in vad]
        segments, info = self._load().transcribe(
            audio, word_timestamps=True, language=language, vad_filter=True)
        words = [
            Word(w.word.strip(), w.start, w.end)
            for seg in segments for w in seg.words if w.word.strip()
        ]
        return Transcript(words, speech, len(audio) / 16000, info.language)
