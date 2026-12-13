#!/usr/bin/env python3
"""End-to-end socket smoke test for LunaAudioHelper (plays the role of Electron main).

Usage: python3 scripts/ipc_smoke.py [path/to/LunaAudioHelper] [--source dual|mic|system] [--seconds 2]

Listens on a temp Unix socket, spawns the helper with --socket, then:
ready (capabilities include "subtitles") -> listDevices -> island.config/island.update
(captions overlay) -> island.config with the bottom subtitles (surface both + the
contract fixture) -> play(24000) +
a short quiet tone over 0x03 -> start -> collect uplink for N seconds -> ping ->
stop -> island hidden -> close. Prints one JSON line summary; exit 0 on success.
"""
import json, math, os, socket, struct, subprocess, sys, tempfile, time

args = sys.argv[1:]
helper = args[0] if args and not args[0].startswith("--") else os.path.join(
    os.path.dirname(__file__), "..", ".build", "debug", "LunaAudioHelper")
source = args[args.index("--source") + 1] if "--source" in args else "dual"
seconds = float(args[args.index("--seconds") + 1]) if "--seconds" in args else 2.0


def frame(ftype, payload):
    return struct.pack(">IB", len(payload), ftype) + payload


def control(obj):
    return frame(0x01, json.dumps(obj).encode())


class Reader:
    def __init__(self, conn):
        self.conn, self.buf = conn, b""

    def next(self, timeout):
        self.conn.settimeout(timeout)
        while True:
            if len(self.buf) >= 5:
                (length, ftype) = struct.unpack(">IB", self.buf[:5])
                if len(self.buf) >= 5 + length:
                    payload, self.buf = self.buf[5:5 + length], self.buf[5 + length:]
                    return ftype, payload
            try:
                chunk = self.conn.recv(65536)
            except TimeoutError:
                return False
            if not chunk:
                return None
            self.buf += chunk


tmpdir = tempfile.mkdtemp(prefix="luna-ipc-")
path = os.path.join(tmpdir, "helper.sock")
server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
server.bind(path)
server.listen(1)
proc = subprocess.Popen([helper, "--socket", path])
conn, _ = server.accept()
reader = Reader(conn)
summary = {"source": source, "seconds": seconds, "events": {}, "replies": [], "uplink": {}}


def drain(until, want=None):
    """Read frames until `until` (monotonic); return early when want(msg) is true."""
    while time.monotonic() < until:
        got = reader.next(max(0.01, until - time.monotonic()))
        if got is None:
            return None
        if got is False:
            continue
        ftype, payload = got
        if ftype == 0x02:
            origin = payload[0]
            stats = summary["uplink"].setdefault(str(origin), {"frames": 0, "badSize": 0})
            stats["frames"] += 1
            stats["badSize"] += len(payload) - 1 != 2560
            continue
        msg = json.loads(payload)
        if "event" in msg:
            summary["events"][msg["event"]] = summary["events"].get(msg["event"], 0) + 1
            if msg["event"] in ("error", "started", "ready"):
                summary.setdefault("detail", {})[msg["event"]] = msg
        else:
            summary["replies"].append({k: msg[k] for k in ("id", "ok", "error") if k in msg})
        if want and want(msg):
            return msg
    return None


ok = True
try:
    ready = drain(time.monotonic() + 5, lambda m: m.get("event") == "ready")
    ok &= ready is not None
    summary["capabilities"] = ready.get("capabilities") if ready else None
    ok &= "subtitles" in (summary["capabilities"] or [])
    conn.sendall(control({"cmd": "listDevices", "id": 1}))
    devices = drain(time.monotonic() + 5, lambda m: m.get("id") == 1)
    ok &= bool(devices and devices.get("ok"))
    summary["inputCount"] = len(devices["result"]["inputs"]) if devices else None

    # Captions island: show it, push a snapshot (newest row last), expect ok replies.
    snapshot = {"sessionId": "smoke", "status": "recording", "elapsedMs": 61000, "display": "bilingual",
                "ttsEnabled": True, "rows": [
                    {"id": "r1", "source": "Hello everyone", "translation": "大家好", "sourceDone": True,
                     "translationDone": True, "origin": "system"},
                    {"id": "r2", "source": "能听到吗", "translation": "", "sourceDone": False,
                     "translationDone": False, "origin": "microphone", "synthetic": False}]}
    conn.sendall(control({"cmd": "island.config", "visible": True, "clickThrough": True, "fontScale": 1.1, "id": 10}))
    conn.sendall(control({"cmd": "island.update", "snapshot": snapshot, "id": 11}))
    island_cfg = drain(time.monotonic() + 5, lambda m: m.get("id") == 10)
    island_upd = drain(time.monotonic() + 5, lambda m: m.get("id") == 11)
    summary["island"] = {"config": bool(island_cfg and island_cfg.get("ok")), "update": bool(island_upd and island_upd.get("ok"))}
    ok &= summary["island"]["config"] and summary["island"]["update"]

    # Bottom subtitles: surface both + subtitle settings, then the cross-language contract fixture.
    conn.sendall(control({"cmd": "island.config", "visible": True, "surface": "both",
                          "subtitles": {"backdrop": True, "fontScale": 1.2,
                                        "placement": {"lastDisplayId": None, "positions": []}}, "id": 13}))
    subs_cfg = drain(time.monotonic() + 5, lambda m: m.get("id") == 13)
    fixture_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "LunaAudioCoreTests",
                                "Fixtures", "island-config-subtitles.json")
    with open(fixture_path) as f:
        fixture = json.load(f)
    fixture["id"] = 14
    conn.sendall(control(fixture))
    subs_fixture = drain(time.monotonic() + 5, lambda m: m.get("id") == 14)
    summary["subtitles"] = {"config": bool(subs_cfg and subs_cfg.get("ok")),
                            "fixture": bool(subs_fixture and subs_fixture.get("ok"))}
    ok &= summary["subtitles"]["config"] and summary["subtitles"]["fixture"]

    # 0.4 s quiet 1 kHz tone at 24 kHz in 100 ms chunks (odd split to exercise byte carry).
    conn.sendall(control({"cmd": "play", "sampleRate": 24000, "volume": 0.3, "id": 2}))
    pcm = b"".join(struct.pack("<h", int(0.05 * 32767 * math.sin(2 * math.pi * 1000 * i / 24000)))
                   for i in range(int(24000 * 0.4)))
    for i in range(0, len(pcm), 4801):
        conn.sendall(frame(0x03, pcm[i:i + 4801]))

    conn.sendall(control({"cmd": "start", "source": source, "id": 3}))
    started = drain(time.monotonic() + 8, lambda m: m.get("id") == 3)
    ok &= bool(started and started.get("ok"))
    t0 = time.monotonic()
    drain(t0 + seconds)
    conn.sendall(control({"cmd": "ping", "id": 4}))
    pong = drain(time.monotonic() + 5, lambda m: m.get("id") == 4)
    summary["ping"] = pong.get("result") if pong else None
    conn.sendall(control({"cmd": "stop", "id": 5}))
    ok &= drain(time.monotonic() + 5, lambda m: m.get("id") == 5) is not None
    conn.sendall(control({"cmd": "island.config", "visible": False, "id": 12}))
    hidden = drain(time.monotonic() + 5, lambda m: m.get("id") == 12)
    summary["island"]["hidden"] = bool(hidden and hidden.get("ok"))
    ok &= summary["island"]["hidden"]
    expected_origins = {"dual": {"1", "2"}, "mic": {"2"}, "system": {"1"}}[source]
    ok &= set(summary["uplink"]) == expected_origins
    ok &= all(s["badSize"] == 0 for s in summary["uplink"].values())
finally:
    conn.close()
    try:
        summary["helperExit"] = proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        proc.kill()
        summary["helperExit"] = "killed"
    server.close()
    os.unlink(path)
    os.rmdir(tmpdir)

summary["ok"] = bool(ok) and summary["helperExit"] == 0
print(json.dumps(summary, ensure_ascii=False))
sys.exit(0 if summary["ok"] else 1)
