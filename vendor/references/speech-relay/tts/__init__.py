"""TTS backends: Coqui (VITS/XTTS), Matcha (stretch), mock."""

from tts.synth import CoquiTTS, SynthResult, create_tts

__all__ = ["CoquiTTS", "SynthResult", "create_tts"]
