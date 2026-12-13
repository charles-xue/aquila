"""aiortc WebRTC server: mic track in → speech-relay pipeline → audio track out.

Highest-signal component of the project: live browser mic → translated speech.

Run:
  python -m transport.webrtc_server --mock
  open http://localhost:8080
"""

from __future__ import annotations

import argparse
import asyncio
import fractions
import logging
import sys
import time
from pathlib import Path
from typing import Set

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

logger = logging.getLogger("webrtc_server")


class SynthesizedAudioTrack:
    """Outbound PCM queue drained as an aiortc MediaStreamTrack."""

    def __init__(self, sample_rate: int = 22050, queue_size: int = 64) -> None:
        from aiortc import MediaStreamTrack
        from av import AudioFrame

        self._AudioFrame = AudioFrame
        self._sample_rate = sample_rate
        self._queue: asyncio.Queue = asyncio.Queue(maxsize=queue_size)
        self._buffer = np.zeros(0, dtype=np.int16)
        self._samples_per_frame = max(sample_rate // 50, 1)  # 20 ms
        self._pts = 0
        self._time_base = fractions.Fraction(1, sample_rate)
        self._ended = False
        parent = self

        class _Track(MediaStreamTrack):
            kind = "audio"

            async def recv(self_inner):
                return await parent._recv()

            def stop(self_inner):
                parent._ended = True
                super().stop()

        self.track = _Track()

    async def _recv(self):
        from av import AudioFrame

        need = self._samples_per_frame
        while len(self._buffer) < need and not self._ended:
            try:
                chunk = await asyncio.wait_for(self._queue.get(), timeout=0.05)
                if chunk is None:
                    self._ended = True
                    break
                self._buffer = np.concatenate([self._buffer, chunk])
            except asyncio.TimeoutError:
                break

        if len(self._buffer) >= need:
            frame_samples = self._buffer[:need]
            self._buffer = self._buffer[need:]
        else:
            frame_samples = np.zeros(need, dtype=np.int16)
            if len(self._buffer):
                frame_samples[: len(self._buffer)] = self._buffer
                self._buffer = np.zeros(0, dtype=np.int16)

        frame = AudioFrame(format="s16", layout="mono", samples=need)
        frame.sample_rate = self._sample_rate
        frame.planes[0].update(frame_samples.tobytes())
        frame.pts = self._pts
        frame.time_base = self._time_base
        self._pts += need
        return frame

    async def enqueue(self, samples: np.ndarray, sample_rate: int) -> None:
        if samples is None or len(samples) == 0:
            return
        if samples.dtype != np.int16:
            samples = (np.clip(samples, -1.0, 1.0) * 32767.0).astype(np.int16)
        if sample_rate != self._sample_rate and len(samples) > 0:
            duration = len(samples) / float(sample_rate)
            n_out = max(int(duration * self._sample_rate), 1)
            x_old = np.linspace(0, 1, num=len(samples), endpoint=False)
            x_new = np.linspace(0, 1, num=n_out, endpoint=False)
            samples = np.interp(x_new, x_old, samples.astype(np.float32)).astype(
                np.int16
            )
        try:
            self._queue.put_nowait(samples)
        except asyncio.QueueFull:
            try:
                self._queue.get_nowait()
            except asyncio.QueueEmpty:
                pass
            try:
                self._queue.put_nowait(samples)
            except asyncio.QueueFull:
                logger.warning("Audio out queue full; dropping chunk")

    def close(self) -> None:
        self._ended = True
        try:
            self._queue.put_nowait(None)
        except asyncio.QueueFull:
            pass


class RelaySession:
    """One browser peer connection wired to a speech-relay pipeline."""

    def __init__(self, pipeline, out_track: SynthesizedAudioTrack, sample_rate: int = 16000):
        self.pipeline = pipeline
        self.out_track = out_track
        self.sample_rate = sample_rate
        self._tasks: Set[asyncio.Task] = set()

        def _on_event(event):
            asyncio.create_task(
                self.out_track.enqueue(
                    event.synthesis.samples, event.synthesis.sample_rate
                )
            )

        self.pipeline.on_event(_on_event)

    async def consume_audio_track(self, track) -> None:
        logger.info("Consuming inbound audio track id=%s", getattr(track, "id", "?"))
        try:
            while True:
                frame = await track.recv()
                arr = frame.to_ndarray()
                if arr.ndim == 2:
                    mono = arr.mean(axis=0 if arr.shape[0] <= 8 else 1)
                else:
                    mono = arr
                if mono.dtype == np.int16:
                    mono = mono.astype(np.float32) / 32768.0
                else:
                    mono = mono.astype(np.float32)
                    peak = float(np.max(np.abs(mono)) + 1e-9)
                    if peak > 1.5:
                        mono = mono / 32768.0

                sr = int(frame.sample_rate)
                if sr != self.sample_rate and len(mono) > 0:
                    duration = len(mono) / float(sr)
                    n_out = max(int(duration * self.sample_rate), 1)
                    x_old = np.linspace(0, 1, num=len(mono), endpoint=False)
                    x_new = np.linspace(0, 1, num=n_out, endpoint=False)
                    mono = np.interp(x_new, x_old, mono).astype(np.float32)

                await self.pipeline.push_audio(mono)
        except Exception as exc:
            logger.info("Inbound track ended: %s", exc)
            try:
                await self.pipeline.flush()
            except Exception:
                pass


def create_app(cfg: dict, mock: bool = False):
    from aiohttp import web
    from aiortc import RTCPeerConnection, RTCSessionDescription
    from aiortc.rtcconfiguration import RTCConfiguration, RTCIceServer

    from pipeline.relay import build_pipeline_from_config

    pcs: Set = set()
    stun = cfg.get("webrtc", {}).get("stun_servers", ["stun:stun.l.google.com:19302"])
    rtc_config = RTCConfiguration(iceServers=[RTCIceServer(urls=stun)])

    base_pipeline = build_pipeline_from_config(cfg, mock=mock, listener_id="webrtc-base")
    sample_rate = int(cfg.get("audio", {}).get("sample_rate", 16000))
    tts_sr = int(cfg.get("tts", {}).get("sample_rate", 22050))
    client_dir = ROOT / "demo" / "web_client"

    async def index(_request):
        return web.FileResponse(client_dir / "index.html")

    async def static_file(request):
        name = request.match_info["name"]
        path = client_dir / name
        if not path.exists() or not path.is_file():
            raise web.HTTPNotFound()
        return web.FileResponse(path)

    async def offer(request):
        params = await request.json()
        offer_sdp = RTCSessionDescription(sdp=params["sdp"], type=params["type"])

        pc = RTCPeerConnection(configuration=rtc_config)
        pcs.add(pc)
        session_id = f"webrtc-{int(time.time() * 1000) % 100000}"

        pipeline = build_pipeline_from_config(cfg, mock=mock, listener_id=session_id)
        if not mock:
            # Share heavy model weights; keep per-session VAD/segmenter
            pipeline.asr = base_pipeline.asr
            pipeline.mt = base_pipeline.mt
            pipeline.tts = base_pipeline.tts

        out = SynthesizedAudioTrack(sample_rate=tts_sr)
        pc.addTrack(out.track)
        session = RelaySession(pipeline, out, sample_rate=sample_rate)

        @pc.on("connectionstatechange")
        async def on_state():
            logger.info("PC %s state=%s", session_id, pc.connectionState)
            if pc.connectionState in ("failed", "closed", "disconnected"):
                await pc.close()
                pcs.discard(pc)
                out.close()

        @pc.on("track")
        def on_track(track):
            logger.info("Track received kind=%s", track.kind)
            if track.kind == "audio":
                task = asyncio.create_task(session.consume_audio_track(track))
                session._tasks.add(task)

        await pc.setRemoteDescription(offer_sdp)
        answer = await pc.createAnswer()
        await pc.setLocalDescription(answer)
        return web.json_response(
            {"sdp": pc.localDescription.sdp, "type": pc.localDescription.type}
        )

    async def health(_request):
        return web.json_response({"ok": True, "peers": len(pcs), "mock": mock})

    async def on_shutdown(_app):
        await asyncio.gather(*[pc.close() for pc in list(pcs)], return_exceptions=True)
        pcs.clear()

    app = web.Application()
    app.router.add_get("/", index)
    app.router.add_get("/static/{name}", static_file)
    app.router.add_post("/offer", offer)
    app.router.add_get("/health", health)
    app.on_shutdown.append(on_shutdown)
    return app


def main(argv=None) -> None:
    parser = argparse.ArgumentParser(description="speech-relay WebRTC server")
    parser.add_argument("--config", default=str(ROOT / "configs" / "default.yaml"))
    parser.add_argument("--host", default=None)
    parser.add_argument("--port", type=int, default=None)
    parser.add_argument(
        "--mock",
        action="store_true",
        help="Use mock ASR/MT/TTS (no model downloads)",
    )
    parser.add_argument("-v", "--verbose", action="store_true")
    args = parser.parse_args(argv)

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )

    from pipeline.relay import load_config

    cfg = load_config(args.config)
    host = args.host or cfg.get("webrtc", {}).get("host", "0.0.0.0")
    port = args.port or int(cfg.get("webrtc", {}).get("port", 8080))

    from aiohttp import web

    app = create_app(cfg, mock=args.mock)
    logger.info("Starting WebRTC server on http://%s:%s (mock=%s)", host, port, args.mock)
    web.run_app(app, host=host, port=port, print=lambda x: logger.info("%s", x))


if __name__ == "__main__":
    main()
