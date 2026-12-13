package community

import (
	"bytes"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"simultrans/core"
	"simultrans/providers/gemini"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

func TestPublicConfigGeminiProvider(t *testing.T) {
	app, err := New(Config{DataDir: t.TempDir(), GeminiKey: "fixture-gemini-key", GeminiModel: "gemini-4-live-translate"})
	if err != nil {
		t.Fatal(err)
	}
	res := httptest.NewRecorder()
	app.ServeHTTP(res, httptest.NewRequest("GET", "/api/config", nil))
	var got struct {
		DefaultProvider string
		Providers       []struct {
			ID, Model       string
			Ready           bool
			TargetLanguages []string
		}
	}
	if err := json.Unmarshal(res.Body.Bytes(), &got); res.Code != http.StatusOK || err != nil {
		t.Fatalf("read config: %d %v", res.Code, err)
	}
	if got.DefaultProvider != "gemini" {
		t.Fatalf("defaultProvider = %q, want gemini", got.DefaultProvider)
	}
	for _, p := range got.Providers {
		if p.ID == "gemini" {
			if !p.Ready || p.Model != "Gemini Live (gemini-4-live-translate)" || !slices.Contains(p.TargetLanguages, "zh") {
				t.Fatalf("unexpected gemini provider metadata: %+v", p)
			}
			return
		}
	}
	t.Fatal("gemini provider missing from /api/config")
}

// geminiMock serves a Gemini Live upstream. Each connection records its target language and
// received audio; on audioStreamEnd it replies with transcripts and 24 kHz audio unique to
// that language, then closes cleanly. failLang makes that language's session return an error.
type geminiMock struct {
	mu      sync.Mutex
	targets []string
	bytes   map[string]int
}

func (m *geminiMock) handler(t *testing.T, failLang string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		ws, err := (&websocket.Upgrader{}).Upgrade(w, r, nil)
		if err != nil {
			t.Error(err)
			return
		}
		defer ws.Close()
		_ = ws.SetReadDeadline(time.Now().Add(5 * time.Second))
		var setup struct {
			Setup struct {
				GenerationConfig struct {
					TranslationConfig struct{ TargetLanguageCode string }
				}
			}
		}
		if err := ws.ReadJSON(&setup); err != nil {
			t.Errorf("upstream setup: %v", err)
			return
		}
		lang := setup.Setup.GenerationConfig.TranslationConfig.TargetLanguageCode
		m.mu.Lock()
		m.targets = append(m.targets, lang)
		m.mu.Unlock()
		if r.URL.Query().Get("key") != "fixture-gemini-key" {
			t.Errorf("upstream key = %q", r.URL.Query().Get("key"))
		}
		if lang == failLang {
			_ = ws.WriteJSON(map[string]any{"error": map[string]any{"message": "quota exceeded for key=fixture-gemini-key"}})
			return
		}
		_ = ws.WriteJSON(map[string]any{"setupComplete": map[string]any{}})
		for {
			var msg struct {
				RealtimeInput struct {
					Audio struct{ MimeType, Data string }
					End   bool `json:"audioStreamEnd"`
				}
			}
			if err := ws.ReadJSON(&msg); err != nil {
				return
			}
			if msg.RealtimeInput.Audio.Data != "" {
				raw, _ := base64.StdEncoding.DecodeString(msg.RealtimeInput.Audio.Data)
				if msg.RealtimeInput.Audio.MimeType != "audio/pcm;rate=16000" {
					t.Errorf("mime = %q", msg.RealtimeInput.Audio.MimeType)
				}
				m.mu.Lock()
				m.bytes[lang] += len(raw)
				m.mu.Unlock()
				continue
			}
			if !msg.RealtimeInput.End {
				continue
			}
			// 4 samples of 24 kHz PCM16; differs per language so sessions can't be mixed up.
			pcm := base64.StdEncoding.EncodeToString([]byte{1, 0, 2, 0, 3, 0, byte(len(lang)), 0})
			for _, content := range []map[string]any{
				{"inputTranscription": map[string]any{"text": "Hello from Tokyo."}},
				{"outputTranscription": map[string]any{"text": "translated-" + lang}},
				{"modelTurn": map[string]any{"parts": []any{map[string]any{"inlineData": map[string]any{"mimeType": "audio/pcm;rate=24000", "data": pcm}}}}},
				{"generationComplete": true},
				{"turnComplete": true},
			} {
				if ws.WriteJSON(map[string]any{"serverContent": content}) != nil {
					return
				}
			}
			_ = ws.WriteMessage(websocket.CloseMessage, websocket.FormatCloseMessage(websocket.CloseNormalClosure, ""))
			return
		}
	}
}

// startGeminiRelay runs the community app with the gemini adapter pointed at the mock and
// returns an authenticated /ws/translate connection after session_started.
func startGeminiRelay(t *testing.T, mock http.HandlerFunc, targets []string) (*App, *websocket.Conn, string) {
	t.Helper()
	upstream := httptest.NewServer(mock)
	t.Cleanup(upstream.Close)
	app := testApp(t, t.TempDir())
	app.providers["gemini"] = gemini.Adapter{
		APIKey: "fixture-gemini-key", Endpoint: "ws" + strings.TrimPrefix(upstream.URL, "http"),
		DrainIdleTimeout: 200 * time.Millisecond,
	}
	server := httptest.NewServer(app)
	t.Cleanup(server.Close)

	status, ticket := request(t, app, "POST", "/api/consumer/ws/session", app.issueToken(), map[string]string{"provider": "gemini"})
	if status != http.StatusOK {
		t.Fatalf("preflight: %d %+v", status, ticket)
	}
	ws, _, err := websocket.DefaultDialer.Dial("ws"+strings.TrimPrefix(server.URL, "http")+"/ws/translate", nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ws.Close() })
	_ = ws.SetReadDeadline(time.Now().Add(5 * time.Second))
	if err := ws.WriteJSON(map[string]any{
		"type": "start", "provider": "gemini", "sessionId": ticket["sessionId"], "ticket": ticket["ticket"],
		"sourceLanguage": "en", "targetLanguages": targets,
	}); err != nil {
		t.Fatal(err)
	}
	var started core.Event
	if err := ws.ReadJSON(&started); err != nil || started.Type != "session_started" {
		t.Fatalf("session_started: %+v %v", started, err)
	}
	return app, ws, ticket["sessionId"].(string)
}

func TestGeminiCommunityStreamEndToEnd(t *testing.T) {
	mock := &geminiMock{bytes: map[string]int{}}
	app, ws, sessionID := startGeminiRelay(t, mock.handler(t, ""), []string{"zh", "pt"})

	// 160 ms of 16 kHz mono PCM16, passed to Gemini unchanged (no resampling).
	if err := ws.WriteMessage(websocket.BinaryMessage, make([]byte, 5120)); err != nil {
		t.Fatal(err)
	}
	if err := ws.WriteJSON(map[string]string{"type": "stop"}); err != nil {
		t.Fatal(err)
	}

	type result struct {
		source, translation, audio string
		rate                       int
	}
	got := map[string]*result{"zh": {}, "pt": {}}
	finished := 0
	for finished < 2 {
		var e core.Event
		if err := ws.ReadJSON(&e); err != nil {
			t.Fatal(err)
		}
		r := got[e.TargetLanguage]
		switch e.Type {
		case "error":
			t.Fatalf("stream failed: %+v", e)
		case "source_done":
			r.source = e.Text
		case "translation_done":
			r.translation = e.Text
		case "audio":
			r.audio = e.Audio
		case "audio_config":
			r.rate = e.SampleRate
		case "state":
			if e.State == "finished" {
				finished++
			}
		}
	}

	mock.mu.Lock()
	defer mock.mu.Unlock()
	slices.Sort(mock.targets)
	if !slices.Equal(mock.targets, []string{"pt-BR", "zh-Hans"}) {
		t.Fatalf("upstream sessions = %v, want one each for pt-BR and zh-Hans", mock.targets)
	}
	for lang, upstreamLang := range map[string]string{"zh": "zh-Hans", "pt": "pt-BR"} {
		if mock.bytes[upstreamLang] != 5120 {
			t.Fatalf("%s upstream audio = %d bytes, want 5120", lang, mock.bytes[upstreamLang])
		}
		r := got[lang]
		wantPCM := []byte{1, 0, 2, 0, 3, 0, byte(len(upstreamLang)), 0}
		if r.source != "Hello from Tokyo." || r.translation != "translated-"+upstreamLang || r.rate != 24000 ||
			r.audio != base64.StdEncoding.EncodeToString(wantPCM) {
			t.Fatalf("%s outputs: %+v", lang, r)
		}
		wavBytes, err := os.ReadFile(filepath.Join(app.cfg.DataDir, "audio", sessionID, "output-"+lang+".wav"))
		if err != nil {
			t.Fatalf("%s WAV not persisted: %v", lang, err)
		}
		if len(wavBytes) != 44+len(wantPCM) || binary.LittleEndian.Uint32(wavBytes[24:28]) != 24000 || !bytes.Equal(wavBytes[44:], wantPCM) {
			t.Fatalf("%s WAV malformed: rate=%d len=%d", lang, binary.LittleEndian.Uint32(wavBytes[24:28]), len(wavBytes))
		}
	}
	if _, err := os.Stat(filepath.Join(app.cfg.DataDir, "audio", sessionID, "input.wav")); err != nil {
		t.Fatalf("input WAV not persisted: %v", err)
	}
}

func TestGeminiCommunityProviderFailureIsSanitized(t *testing.T) {
	mock := &geminiMock{bytes: map[string]int{}}
	_, ws, _ := startGeminiRelay(t, mock.handler(t, "zh-Hans"), []string{"zh"})
	if err := ws.WriteMessage(websocket.BinaryMessage, make([]byte, 640)); err != nil {
		t.Fatal(err)
	}
	for {
		var e core.Event
		if err := ws.ReadJSON(&e); err != nil {
			t.Fatalf("no error event before close: %v", err)
		}
		if e.Type == "error" {
			if e.Error == "" || strings.Contains(e.Error, "fixture-gemini-key") {
				t.Fatalf("public error = %q", e.Error)
			}
			return
		}
		if e.Type == "state" && e.State == "finished" {
			t.Fatal("provider failure reported as finished")
		}
	}
}

func TestGeminiKeyNotExposedInPublicConfig(t *testing.T) {
	app, err := New(Config{DataDir: t.TempDir(), GeminiKey: "fixture-gemini-key"})
	if err != nil {
		t.Fatal(err)
	}
	res := httptest.NewRecorder()
	app.ServeHTTP(res, httptest.NewRequest("GET", "/api/config", nil))
	if strings.Contains(res.Body.String(), "fixture-gemini-key") {
		t.Fatal("API key leaked in /api/config")
	}
}
