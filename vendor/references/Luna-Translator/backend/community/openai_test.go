package community

import (
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"simultrans/core"
	"simultrans/providers/openai"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

func TestPublicConfigOpenAIProviderDefault(t *testing.T) {
	app, err := New(Config{
		DataDir:     t.TempDir(),
		OpenAIKey:   "fixture-openai-key",
		OpenAIModel: "gpt-realtime-mini",
	})
	if err != nil {
		t.Fatal(err)
	}
	res := httptest.NewRecorder()
	app.ServeHTTP(res, httptest.NewRequest("GET", "/api/config", nil))
	var got struct {
		DefaultProvider string
		Providers       []struct {
			ID                   string
			Ready                bool
			Model                string
			SourceLanguages      []string
			TargetLanguages      []string
			AudioTargetLanguages []string
		}
	}
	if err := json.Unmarshal(res.Body.Bytes(), &got); res.Code != http.StatusOK || err != nil {
		t.Fatalf("read config: %d %v", res.Code, err)
	}
	if got.DefaultProvider != "openai" {
		t.Fatalf("defaultProvider = %q, want openai", got.DefaultProvider)
	}
	var found bool
	for _, p := range got.Providers {
		if p.ID != "openai" {
			continue
		}
		found = true
		if !p.Ready || p.Model != "OpenAI Realtime (gpt-realtime-mini)" {
			t.Fatalf("unexpected openai provider metadata: %+v", p)
		}
		if !slices.Contains(p.SourceLanguages, "ja") || !slices.Contains(p.SourceLanguages, "en") || !slices.Contains(p.SourceLanguages, "zh") {
			t.Fatalf("missing expected openai sourceLanguages: %+v", p.SourceLanguages)
		}
		if !slices.Contains(p.AudioTargetLanguages, "en") || !slices.Contains(p.AudioTargetLanguages, "zh") {
			t.Fatalf("missing expected openai audioTargetLanguages: %+v", p.AudioTargetLanguages)
		}
	}
	if !found {
		t.Fatalf("openai provider missing from /api/config: %+v", got.Providers)
	}
}

func TestOpenAICommunityStreamEndToEnd(t *testing.T) {
	var upstreamAudioBytes int
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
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
			t.Errorf("upstream session.update: %+v %v", update, err)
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
				upstreamAudioBytes += len(raw)
			case "response.create":
				for _, payload := range []map[string]any{
					{"type": "response.created"},
					{"type": "conversation.item.input_audio_transcription.completed", "item_id": "in_1", "transcript": "Hello from Tokyo."},
					{"type": "response.output_audio_transcript.done", "item_id": "out_1", "transcript": "来自东京的问候。"},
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

	app := testApp(t, t.TempDir())
	app.providers["openai"] = openai.Adapter{
		APIKey:   "fixture-openai-key",
		Endpoint: "ws" + strings.TrimPrefix(upstream.URL, "http"),
	}
	server := httptest.NewServer(app)
	defer server.Close()

	status, ticket := request(t, app, "POST", "/api/consumer/ws/session", app.issueToken(), map[string]string{"provider": "openai"})
	if status != http.StatusOK {
		t.Fatalf("preflight: %d %+v", status, ticket)
	}
	ws, _, err := websocket.DefaultDialer.Dial("ws"+strings.TrimPrefix(server.URL, "http")+"/ws/translate", nil)
	if err != nil {
		t.Fatal(err)
	}
	defer ws.Close()
	_ = ws.SetReadDeadline(time.Now().Add(5 * time.Second))

	if err := ws.WriteJSON(map[string]any{
		"type": "start", "provider": "openai", "sessionId": ticket["sessionId"], "ticket": ticket["ticket"],
		"sourceLanguage": "en", "targetLanguages": []string{"zh"},
	}); err != nil {
		t.Fatal(err)
	}
	var started core.Event
	if err := ws.ReadJSON(&started); err != nil || started.Type != "session_started" {
		t.Fatalf("session_started: %+v %v", started, err)
	}

	// Send 160ms of 16 kHz mono PCM16 (5120 bytes -> resampled to 7680 bytes at 24 kHz).
	if err := ws.WriteMessage(websocket.BinaryMessage, make([]byte, 5120)); err != nil {
		t.Fatal(err)
	}
	if err := ws.WriteJSON(map[string]string{"type": "stop"}); err != nil {
		t.Fatal(err)
	}

	var source, translation, audio string
	for {
		var event core.Event
		if err := ws.ReadJSON(&event); err != nil {
			t.Fatal(err)
		}
		switch event.Type {
		case "source_done":
			source = event.Text
		case "translation_done":
			translation = event.Text
		case "audio":
			audio = event.Audio
		case "error":
			t.Fatalf("OpenAI stream failed: %+v", event)
		}
		if event.Type == "state" && event.State == "finished" {
			break
		}
	}

	if upstreamAudioBytes != 7680 {
		t.Fatalf("upstream received %d bytes, want 7680 (24 kHz resampled)", upstreamAudioBytes)
	}
	if source != "Hello from Tokyo." || translation != "来自东京的问候。" || audio != "AQACAA==" {
		t.Fatalf("unexpected OpenAI stream outputs: %q, %q, %q", source, translation, audio)
	}
	if _, err := os.Stat(filepath.Join(app.cfg.DataDir, "audio", ticket["sessionId"].(string), "output-zh.wav")); err != nil {
		t.Fatalf("translated WAV not persisted: %v", err)
	}
}
