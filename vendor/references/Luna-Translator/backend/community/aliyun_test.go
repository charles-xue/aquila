package community

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"simultrans/core"
	"simultrans/providers/aliyun"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

func TestPublicConfigProviderSourceLanguages(t *testing.T) {
	for _, test := range []struct {
		name, enabled, key string
		want               []string
	}{
		{name: "disabled", enabled: "false"},
		{name: "unconfigured", enabled: "true"},
		{name: "ready", enabled: "true", key: "fixture", want: []string{"zh", "en", "de", "es", "it", "sv", "fr", "nl", "da"}},
	} {
		t.Run(test.name, func(t *testing.T) {
			t.Setenv("ENABLE_BAILIAN_TRANSLATE", test.enabled)
			app, err := New(Config{DataDir: t.TempDir(), AliyunKey: test.key, Workspace: "fixture-workspace", LunaKey: "fixture-luna", LunaURL: "ws://localhost"})
			if err != nil {
				t.Fatal(err)
			}
			res := httptest.NewRecorder()
			app.ServeHTTP(res, httptest.NewRequest("GET", "/api/config", nil))
			var got struct {
				DefaultProvider         string
				ConsumerSourceLanguages []string
				Providers               []struct {
					ID                   string
					Ready                bool
					SourceLanguages      []string
					TargetLanguages      []string
					AudioTargetLanguages []string
				}
			}
			if err := json.Unmarshal(res.Body.Bytes(), &got); res.Code != http.StatusOK || err != nil {
				t.Fatalf("read config: %d %v", res.Code, err)
			}
			wantCommon := []string{"zh", "en"}
			if got.DefaultProvider != "luna" || !reflect.DeepEqual(got.ConsumerSourceLanguages, wantCommon) {
				t.Fatalf("changed legacy config: %+v", got)
			}
			count := 1
			if test.enabled == "true" {
				count = 2
			}
			if len(got.Providers) != count || got.Providers[0].ID != "luna" || !reflect.DeepEqual(got.Providers[0].SourceLanguages, wantCommon) {
				t.Fatalf("unexpected providers: %+v", got.Providers)
			}
			if !slices.Contains(got.Providers[0].TargetLanguages, "yue") || !slices.Contains(got.Providers[0].AudioTargetLanguages, "yue") {
				t.Fatalf("Luna did not advertise Cantonese text and audio: %+v", got.Providers[0])
			}
			if count == 2 {
				entry := got.Providers[1]
				if entry.ID != "aliyun" || entry.Ready != (test.want != nil) || !reflect.DeepEqual(entry.SourceLanguages, test.want) {
					t.Fatalf("unexpected Aliyun config: %+v", entry)
				}
				if entry.Ready && (!slices.Contains(entry.TargetLanguages, "sw") || slices.Contains(entry.AudioTargetLanguages, "sw") || slices.Contains(entry.TargetLanguages, "yue")) {
					t.Fatalf("unexpected Aliyun output capabilities: %+v", entry)
				}
			}
		})
	}
}

func TestAliyunGermanCommunityStream(t *testing.T) {
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ws, err := (&websocket.Upgrader{}).Upgrade(w, r, nil)
		if err != nil {
			t.Error(err)
			return
		}
		defer ws.Close()
		_ = ws.SetReadDeadline(time.Now().Add(3 * time.Second))
		_ = ws.SetWriteDeadline(time.Now().Add(3 * time.Second))
		var update struct {
			Type    string
			Session struct {
				ASR         map[string]string `json:"input_audio_transcription"`
				Translation map[string]string
			}
		}
		if err := ws.ReadJSON(&update); err != nil || update.Type != "session.update" || update.Session.ASR["language"] != "de" || update.Session.Translation["language"] != "en" {
			t.Errorf("upstream session.update: %+v %v", update, err)
			return
		}
		var audio map[string]string
		if err := ws.ReadJSON(&audio); err != nil || audio["type"] != "input_audio_buffer.append" || audio["audio"] != "AQACAA==" {
			t.Errorf("upstream audio: %+v %v", audio, err)
			return
		}
		var finish map[string]string
		if err := ws.ReadJSON(&finish); err != nil || finish["type"] != "session.finish" {
			t.Errorf("upstream finish: %+v %v", finish, err)
			return
		}
		for _, payload := range []map[string]string{
			{"type": "conversation.item.input_audio_transcription.completed", "transcript": "Guten Morgen."},
			{"type": "response.audio_transcript.done", "transcript": "Good morning."},
			{"type": "response.audio.delta", "delta": "AQACAA=="},
			{"type": "session.finished"},
		} {
			if err := ws.WriteJSON(payload); err != nil {
				t.Error(err)
				return
			}
		}
	}))
	defer upstream.Close()

	app := testApp(t, t.TempDir())
	app.providers["aliyun"] = aliyun.Adapter{APIKey: "fixture", Endpoint: "ws" + strings.TrimPrefix(upstream.URL, "http")}
	app.providers["luna"] = completionTestProvider{}
	server := httptest.NewServer(app)
	defer server.Close()

	for _, provider := range []string{"demo", "luna", "aliyun"} {
		t.Run(provider, func(t *testing.T) {
			status, ticket := request(t, app, "POST", "/api/consumer/ws/session", app.issueToken(), map[string]string{"provider": provider})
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
				"type": "start", "provider": provider, "sessionId": ticket["sessionId"], "ticket": ticket["ticket"],
				"sourceLanguage": "de", "targetLanguages": []string{"en"},
			}); err != nil {
				t.Fatal(err)
			}
			var started core.Event
			if err := ws.ReadJSON(&started); err != nil {
				t.Fatal(err)
			}
			if provider != "aliyun" {
				if started.Type != "error" || started.Error != "Invalid language selection" {
					t.Fatalf("unexpected German session: %+v", started)
				}
				return
			}
			if started.Type != "session_started" {
				t.Fatalf("did not start German session: %+v", started)
			}
			if err := ws.WriteMessage(websocket.BinaryMessage, []byte{1, 0, 2, 0}); err != nil {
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
					t.Fatalf("German stream failed: %+v", event)
				}
				if event.Type == "state" && event.State == "finished" {
					break
				}
			}
			if source != "Guten Morgen." || translation != "Good morning." || audio != "AQACAA==" {
				t.Fatalf("missing German stream output: %q, %q, %q", source, translation, audio)
			}
			if _, err := os.Stat(filepath.Join(app.cfg.DataDir, "audio", ticket["sessionId"].(string), "output-en.wav")); err != nil {
				t.Fatalf("finished before translated audio was saved: %v", err)
			}
		})
	}
}
