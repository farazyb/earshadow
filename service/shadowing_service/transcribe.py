"""faster-whisper word timings and Silero VAD speech intervals."""
from __future__ import annotations

import os
import wave
from dataclasses import dataclass
from pathlib import Path

import numpy as np

from .segmenter import Word


@dataclass
class Transcript:
    words: list[Word]
    speech: list[tuple[float, float]]
    duration: float
    language: str


def read_wav(path: Path) -> np.ndarray:
    """Reads the 16 kHz mono WAV media.extract_speech_wav wrote.

    faster-whisper's own decoder goes through PyAV, whose version has to match
    the library; ffmpeg already did the decoding, so skip it.
    """
    with wave.open(str(path), "rb") as f:
        if (f.getframerate(), f.getnchannels(), f.getsampwidth()) != (16000, 1, 2):
            raise ValueError("expected 16 kHz mono 16-bit WAV")
        pcm = np.frombuffer(f.readframes(f.getnframes()), dtype=np.int16)
    return pcm.astype(np.float32) / 32768.0


def choose_device(setting: str, cuda_devices: int) -> tuple[str, str]:
    """Device and compute type for WHISPER_DEVICE (auto, cuda or cpu).

    ctranslate2 has no float16 on the CPU, so that type goes with CUDA only.
    """
    if setting == "cuda" or (setting == "auto" and cuda_devices > 0):
        return "cuda", "float16"
    return "cpu", "int8"


class Transcriber:
    """Loads the model once; the GPU handles one recording at a time."""

    def __init__(self) -> None:
        self._model = None
        self.device = os.environ.get("WHISPER_DEVICE", "auto")
        self.model_name = os.environ.get("WHISPER_MODEL", "small.en")

    def _load(self):
        if self._model is None:
            import ctranslate2
            from faster_whisper import WhisperModel

            device, compute = choose_device(
                self.device, ctranslate2.get_cuda_device_count())
            self._model = WhisperModel(
                self.model_name, device=device, compute_type=compute,
                download_root=os.environ.get("WHISPER_CACHE"))
        return self._model

    def transcribe(self, wav: Path, language: str = "en") -> Transcript:
        from faster_whisper.vad import VadOptions, get_speech_timestamps

        audio = read_wav(wav)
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
