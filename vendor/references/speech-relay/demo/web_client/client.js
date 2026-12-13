/**
 * Minimal WebRTC client for speech-relay.
 * getUserMedia → RTCPeerConnection → POST /offer → play remote TTS audio
 */
(() => {
  const btnStart = document.getElementById("btnStart");
  const btnStop = document.getElementById("btnStop");
  const statusEl = document.getElementById("status");
  const logEl = document.getElementById("log");
  const micBar = document.getElementById("micBar");
  const remoteAudio = document.getElementById("remoteAudio");

  let pc = null;
  let localStream = null;
  let meterRaf = null;
  let audioCtx = null;

  function log(msg) {
    const ts = new Date().toISOString().slice(11, 23);
    logEl.textContent += `[${ts}] ${msg}\n`;
    logEl.scrollTop = logEl.scrollHeight;
  }

  function setStatus(text, cls) {
    statusEl.textContent = text;
    statusEl.className = "status" + (cls ? " " + cls : "");
  }

  function startMeter(stream) {
    try {
      audioCtx = new (window.AudioContext || window.webkitAudioContext)();
      const src = audioCtx.createMediaStreamSource(stream);
      const analyser = audioCtx.createAnalyser();
      analyser.fftSize = 256;
      src.connect(analyser);
      const data = new Uint8Array(analyser.frequencyBinCount);

      const tick = () => {
        analyser.getByteTimeDomainData(data);
        let sum = 0;
        for (let i = 0; i < data.length; i++) {
          const v = (data[i] - 128) / 128;
          sum += v * v;
        }
        const rms = Math.sqrt(sum / data.length);
        const pct = Math.min(100, Math.round(rms * 350));
        micBar.style.width = pct + "%";
        meterRaf = requestAnimationFrame(tick);
      };
      tick();
    } catch (e) {
      log("meter unavailable: " + e.message);
    }
  }

  function stopMeter() {
    if (meterRaf) cancelAnimationFrame(meterRaf);
    meterRaf = null;
    micBar.style.width = "0%";
    if (audioCtx) {
      audioCtx.close().catch(() => {});
      audioCtx = null;
    }
  }

  async function start() {
    btnStart.disabled = true;
    setStatus("connecting…");
    log("requesting microphone");

    try {
      localStream = await navigator.mediaDevices.getUserMedia({
        audio: {
          echoCancellation: true,
          noiseSuppression: true,
          channelCount: 1,
        },
        video: false,
      });
      startMeter(localStream);
      log("mic acquired");

      pc = new RTCPeerConnection({
        iceServers: [{ urls: "stun:stun.l.google.com:19302" }],
      });

      pc.onconnectionstatechange = () => {
        log("pc state: " + pc.connectionState);
        if (pc.connectionState === "connected") {
          setStatus("live", "live");
        } else if (
          pc.connectionState === "failed" ||
          pc.connectionState === "disconnected"
        ) {
          setStatus(pc.connectionState, "err");
        }
      };

      pc.ontrack = (ev) => {
        log("remote track: " + ev.track.kind);
        if (ev.streams && ev.streams[0]) {
          remoteAudio.srcObject = ev.streams[0];
        } else {
          const ms = new MediaStream([ev.track]);
          remoteAudio.srcObject = ms;
        }
        remoteAudio.play().catch((e) => log("audio play blocked: " + e.message));
      };

      for (const track of localStream.getAudioTracks()) {
        pc.addTrack(track, localStream);
      }

      const offer = await pc.createOffer();
      await pc.setLocalDescription(offer);

      // Wait briefly for ICE gathering (simple demo; trickle not used)
      await waitIceComplete(pc, 2000);

      log("POST /offer");
      const res = await fetch("/offer", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          sdp: pc.localDescription.sdp,
          type: pc.localDescription.type,
        }),
      });
      if (!res.ok) {
        throw new Error("offer failed: HTTP " + res.status);
      }
      const answer = await res.json();
      await pc.setRemoteDescription(answer);
      log("remote description set");
      btnStop.disabled = false;
      setStatus("negotiating…");
    } catch (e) {
      log("error: " + e.message);
      setStatus("error", "err");
      await stop();
      btnStart.disabled = false;
    }
  }

  function waitIceComplete(peer, timeoutMs) {
    if (peer.iceGatheringState === "complete") {
      return Promise.resolve();
    }
    return new Promise((resolve) => {
      const t = setTimeout(resolve, timeoutMs);
      peer.onicegatheringstatechange = () => {
        if (peer.iceGatheringState === "complete") {
          clearTimeout(t);
          resolve();
        }
      };
    });
  }

  async function stop() {
    log("stopping");
    stopMeter();
    if (localStream) {
      localStream.getTracks().forEach((t) => t.stop());
      localStream = null;
    }
    if (pc) {
      pc.close();
      pc = null;
    }
    remoteAudio.srcObject = null;
    btnStart.disabled = false;
    btnStop.disabled = true;
    setStatus("idle");
  }

  btnStart.addEventListener("click", start);
  btnStop.addEventListener("click", stop);

  // Health ping
  fetch("/health")
    .then((r) => r.json())
    .then((j) => log("server ok mock=" + j.mock + " peers=" + j.peers))
    .catch(() => log("server health check failed — is webrtc_server running?"));
})();
