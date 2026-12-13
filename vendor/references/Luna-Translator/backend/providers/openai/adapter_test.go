package openai

import (
	"context"
	"encoding/base64"
	"encoding/binary"
	"math"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gorilla/websocket"

	"simultrans/core"
)

func TestAdapterReadyAndEndpoint(t *testing.T) {
	if (Adapter{}).Ready() {
		t.Fatal("empty adapter should not be ready")
	}
	a := Adapter{APIKey: "fixture-key"}
	if !a.Ready() {
		t.Fatal("adapter with key should be ready")
	}
	got, err := a.endpointURL()
	if err != nil {
		t.Fatalf("endpointURL: %v", err)
	}
	want := "wss://api.openai.com/v1/realtime?model=gpt-realtime"
	if got != want {
		t.Fatalf("endpointURL = %q, want %q", got, want)
	}

	custom := Adapter{APIKey: "fixture-key", Endpoint: "wss://gateway.example.com/realtime?api-version=2026", Model: "gpt-realtime-mini"}
	got, err = custom.endpointURL()
	if err != nil {
		t.Fatalf("custom endpointURL: %v", err)
	}
	if !strings.Contains(got, "api-version=2026") || !strings.Contains(got, "model=gpt-realtime-mini") {
		t.Fatalf("unexpected custom endpointURL: %q", got)
	}
}

func TestSessionUpdatePayload(t *testing.T) {
	a := Adapter{APIKey: "fixture-key", Voice: "marin", TranscribeModel: "gpt-4o-mini-transcribe"}
	payload := a.sessionUpdatePayload(core.SessionConfig{
		SourceLanguage: "en",
		TargetLanguage: "zh",
		Voice:          "Tina", // unsupported by OpenAI; should fall back to configured voice "marin"
	})
	if payload["type"] != "session.update" {
		t.Fatalf("unexpected type: %v", payload["type"])
	}
	session := payload["session"].(map[string]any)
	if session["type"] != "realtime" {
		t.Fatalf("session.type = %v, want realtime", session["type"])
	}
	modalities := session["output_modalities"].([]string)
	if len(modalities) != 1 || modalities[0] != "audio" {
		t.Fatalf("output_modalities = %v, want [audio]", modalities)
	}
	instructions := session["instructions"].(string)
	if !strings.Contains(instructions, "English") || !strings.Contains(instructions, "Chinese (Simplified)") {
		t.Fatalf("instructions missing languages: %q", instructions)
	}
	audio := session["audio"].(map[string]any)
	output := audio["output"].(map[string]any)
	if output["voice"] != "marin" {
		t.Fatalf("voice = %v, want marin", output["voice"])
	}

	textOnly := a.sessionUpdatePayload(core.SessionConfig{SourceLanguage: "zh", TargetLanguage: "en", TextOnly: true})
	textSession := textOnly["session"].(map[string]any)
	textMods := textSession["output_modalities"].([]string)
	if len(textMods) != 1 || textMods[0] != "text" {
		t.Fatalf("textOnly output_modalities = %v, want [text]", textMods)
	}
	if _, hasOutput := textSession["audio"].(map[string]any)["output"]; hasOutput {
		t.Fatal("textOnly session should not include audio.output")
	}
}

func TestPCM16Resampler16To24(t *testing.T) {
	// Generate 320 samples (20ms at 16 kHz) of a 440 Hz sine wave, split into odd-sized chunks.
	const totalIn = 320
	raw := make([]byte, totalIn*2)
	for i := 0; i < totalIn; i++ {
		sample := int16(math.Round(16000 * math.Sin(2*math.Pi*440*float64(i)/16000.0)))
		binary.LittleEndian.PutUint16(raw[i*2:], uint16(sample))
	}

	r := newPCM16Resampler16To24()
	var out []byte
	out = append(out, r.Process(raw[:102])...)  // 51 samples (odd)
	out = append(out, r.Process(raw[102:300])...)
	out = append(out, r.Process(raw[300:])...)

	wantSamples := totalIn * 3 / 2
	if gotSamples := len(out) / 2; gotSamples != wantSamples {
		t.Fatalf("resampled length = %d samples, want %d", gotSamples, wantSamples)
	}
	// Verify zero-crossing count matches a 440 Hz sine over 20ms (~17-18 zero crossings).
	crossings := 0
	prev := int16(binary.LittleEndian.Uint16(out[0:]))
	for i := 1; i < len(out)/2; i++ {
		cur := int16(binary.LittleEndian.Uint16(out[i*2:]))
		if (prev < 0 && cur >= 0) || (prev > 0 && cur <= 0) {
			crossings++
		}
		prev = cur
	}
	if crossings < 16 || crossings > 19 {
		t.Fatalf("unexpected zero crossings for 440Hz sine: %d", crossings)
	}
}

func TestStreamNormalizerGAAndLegacyEvents(t *testing.T) {
	n := &streamNormalizer{}

	// Source delta + completed
	ev, ok := n.normalize("conversation.item.input_audio_transcription.delta", map[string]any{"delta": "Hello "})
	if !ok || ev.Type != "source_update" || ev.Text != "Hello" {
		t.Fatalf("source delta: %+v %v", ev, ok)
	}
	ev, ok = n.normalize("conversation.item.input_audio_transcription.completed", map[string]any{
		"item_id":    "item_1",
		"transcript": "Hello world.",
	})
	if !ok || ev.Type != "source_done" || ev.Text != "Hello world." || ev.SegmentID != "item_1" {
		t.Fatalf("source completed: %+v %v", ev, ok)
	}

	// GA translation delta + done
	ev, ok = n.normalize("response.output_audio_transcript.delta", map[string]any{"delta": "你好"})
	if !ok || ev.Type != "translation_update" || ev.Text != "你好" {
		t.Fatalf("GA translation delta: %+v %v", ev, ok)
	}
	ev, ok = n.normalize("response.output_audio_transcript.done", map[string]any{
		"item_id":    "resp_item_1",
		"transcript": "你好，世界。",
	})
	if !ok || ev.Type != "translation_done" || ev.Text != "你好，世界。" || ev.SegmentID != "resp_item_1" {
		t.Fatalf("GA translation done: %+v %v", ev, ok)
	}

	// Legacy audio delta
	audioBytes := make([]byte, 480) // 10ms at 24 kHz PCM16
	b64 := base64.StdEncoding.EncodeToString(audioBytes)
	ev, ok = n.normalize("response.audio.delta", map[string]any{"response_id": "resp_1", "delta": b64})
	if !ok || ev.Type != "audio" || ev.Audio != b64 || ev.AudioDurationMs == nil || math.Abs(*ev.AudioDurationMs-10.0) > 0.01 {
		t.Fatalf("audio delta: %+v %v", ev, ok)
	}
}

func TestAdapterRunEndToEndMock(t *testing.T) {
	var receivedAuth string
	var receivedAudioBytes int
	var gotCommit, gotCreate bool

	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		receivedAuth = r.Header.Get("Authorization")
		ws, err := (&websocket.Upgrader{}).Upgrade(w, r, nil)
		if err != nil {
			t.Error(err)
			return
		}
		defer ws.Close()
		_ = ws.SetReadDeadline(time.Now().Add(5 * time.Second))
		_ = ws.SetWriteDeadline(time.Now().Add(5 * time.Second))

		var update map[string]any
		if err := ws.ReadJSON(&update); err != nil || update["type"] != "session.update" {
			t.Errorf("expected session.update, got %+v (%v)", update, err)
			return
		}
		_ = ws.WriteJSON(map[string]any{"type": "session.updated"})

		for {
			var msg map[string]any
			if err := ws.ReadJSON(&msg); err != nil {
				return
			}
			switch msg["type"] {
			case "input_audio_buffer.append":
				raw, err := base64.StdEncoding.DecodeString(msg["audio"].(string))
				if err != nil {
					t.Errorf("decode audio: %v", err)
					return
				}
				receivedAudioBytes += len(raw)
			case "input_audio_buffer.commit":
				gotCommit = true
			case "response.create":
				gotCreate = true
				for _, payload := range []map[string]any{
					{"type": "response.created"},
					{"type": "conversation.item.input_audio_transcription.completed", "item_id": "in_1", "transcript": "Good morning."},
					{"type": "response.output_audio_transcript.delta", "delta": "早上好。"},
					{"type": "response.output_audio_transcript.done", "item_id": "out_1", "transcript": "早上好。"},
					{"type": "response.output_audio.delta", "item_id": "out_1", "delta": "AQACAA=="},
					{"type": "response.done"},
				} {
					if err := ws.WriteJSON(payload); err != nil {
						t.Error(err)
						return
					}
				}
				return
			}
		}
	}))
	defer upstream.Close()

	adapter := Adapter{
		APIKey:   "sk-test-fixture",
		Endpoint: "ws" + strings.TrimPrefix(upstream.URL, "http"),
	}
	audio := make(chan []byte, 4)
	events := make(chan core.Event, 32)
	// Send 160ms of 16 kHz PCM16 (2560 samples = 5120 bytes -> 7680 bytes at 24 kHz)
	audio <- make([]byte, 5120)
	close(audio)

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := adapter.Run(ctx, core.SessionConfig{SourceLanguage: "en", TargetLanguage: "zh"}, audio, events); err != nil {
		t.Fatalf("Run failed: %v", err)
	}
	close(events)

	if receivedAuth != "Bearer sk-test-fixture" {
		t.Fatalf("auth = %q", receivedAuth)
	}
	if receivedAudioBytes != 7680 {
		t.Fatalf("receivedAudioBytes = %d, want 7680 (1.5x 5120)", receivedAudioBytes)
	}
	if !gotCommit || !gotCreate {
		t.Fatalf("expected commit and response.create on stop (commit=%v create=%v)", gotCommit, gotCreate)
	}

	var sawReady, sawAudioCfg, sawSource, sawTrans, sawAudio, sawFinished bool
	for ev := range events {
		switch ev.Type {
		case "audio_config":
			if ev.SampleRate == 24000 {
				sawAudioCfg = true
			}
		case "state":
			if ev.State == "ready" {
				sawReady = true
			}
			if ev.State == "finished" {
				sawFinished = true
			}
		case "source_done":
			if ev.Text == "Good morning." {
				sawSource = true
			}
		case "translation_done":
			if ev.Text == "早上好。" {
				sawTrans = true
			}
		case "audio":
			if ev.Audio == "AQACAA==" {
				sawAudio = true
			}
		case "error":
			t.Fatalf("unexpected error event: %+v", ev)
		}
	}
	if !sawReady || !sawAudioCfg || !sawSource || !sawTrans || !sawAudio || !sawFinished {
		t.Fatalf("missing expected events: ready=%v audioCfg=%v source=%v trans=%v audio=%v finished=%v",
			sawReady, sawAudioCfg, sawSource, sawTrans, sawAudio, sawFinished)
	}
}
