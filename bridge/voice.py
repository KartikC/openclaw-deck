"""Run Whisper and Piper on the host. No speaker, microphone or remote TTS."""

from __future__ import annotations

import io
import re
import subprocess
import sys
import tempfile
from pathlib import Path

VOICE = "en_US-ljspeech-medium"
VOICE_LIMIT = 1100
AUDIO_LIMIT = 1_200_000


def spoken_text(message):
    """Keep list items distinct in speech. Never edit the saved card."""
    lines = []
    for line in message.splitlines():
        line = re.sub(r"https?://\S+", "link", line)
        line = re.sub(r"^[•*\-]+\s+", "", line.strip())
        line = re.sub(r"[\s*#_`]+", " ", line).strip()
        if line:
            lines.append(line if line[-1] in ".?!…" else line + ".")
    phrase = " ".join(lines)
    if len(phrase) > VOICE_LIMIT:
        phrase = phrase[:VOICE_LIMIT].rsplit(" ", 1)[0] + "."
    if not phrase:
        raise ValueError("No speakable text")
    return phrase


class Speech:
    def __init__(self, model: str | None, voices: Path | None):
        self.name = model
        self.directory = voices
        self.whisper = None

    def load(self):
        from faster_whisper import WhisperModel

        if self.whisper is None:
            self.whisper = WhisperModel(
                self.name, device="cpu", compute_type="int8", cpu_threads=3
            )
        return self.whisper

    def transcribe(self, audio: bytes) -> str:
        import av

        if not self.name or len(audio) > AUDIO_LIMIT or audio[4:8] != b"ftyp":
            raise ValueError("Expected an M4A recording")
        # Decode a bounded mono PCM buffer, never a URL or playlist.
        import numpy as np

        with av.open(
            io.BytesIO(audio),
            mode="r",
            format="mov",
            options={"enable_drefs": "0", "use_absolute_path": "0"},
        ) as container:
            if (
                len(container.streams) != 1
                or len(container.streams.audio) != 1
                or container.streams.audio[0].codec_context.name != "aac"
            ):
                raise ValueError("Expected one AAC stream")
            convert = av.AudioResampler(format="fltp", layout="mono", rate=16000)
            pcs = []
            total = 0
            for frame in container.decode(audio=0):
                for out in convert.resample(frame):
                    total += out.samples
                    if total > 16000 * 65:
                        raise ValueError("Recording exceeds one minute")
                    pcs.append(out.to_ndarray().flatten())
            if total < 6400:
                raise ValueError("Recording is too short")
            pcm = np.concatenate(pcs)
        segments, _ = self.load().transcribe(pcm, vad_filter=True)
        text = " ".join(s.text.strip() for s in segments).strip()
        if not text or len(text) > 5000:
            raise ValueError("Could not transcribe that audio")
        return text

    def speak(self, message: str) -> bytes:
        if not self.directory:
            raise ValueError("Voice not installed")
        import imageio_ffmpeg

        phrase = spoken_text(message)
        with tempfile.TemporaryDirectory(prefix="deck-speech-") as name:
            wave = Path(name) / "reply.wav"
            result = Path(name) / "reply.m4a"
            model = self.directory / (VOICE + ".onnx")
            subprocess.run(
                [
                    sys.executable,
                    "-m",
                    "piper_tts",
                    "-m",
                    str(model),
                    "-f",
                    str(wave),
                    "--sentence-silence",
                    "0.20",
                    "--length-scale",
                    "1.08",
                    "--noise-scale",
                    "0.45",
                    "--noise-w-scale",
                    "0.42",
                ],
                input=(phrase + "\n").encode(),
                cwd=name,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=120,
                check=True,
            )
            subprocess.run(
                [
                    imageio_ffmpeg.get_ffmpeg_exe(),
                    "-nostdin",
                    "-loglevel",
                    "error",
                    "-i",
                    str(wave),
                    "-t",
                    "110",
                    "-map_metadata",
                    "-1",
                    "-c:a",
                    "aac",
                    "-b:a",
                    "64k",
                    "-ac",
                    "1",
                    "-ar",
                    "24000",
                    str(result),
                ],
                check=True,
                capture_output=True,
                timeout=35,
            )
            audio = result.read_bytes()
            if not 256 < len(audio) <= AUDIO_LIMIT or audio[4:8] != b"ftyp":
                raise ValueError("Audio unavailable")
            return audio
