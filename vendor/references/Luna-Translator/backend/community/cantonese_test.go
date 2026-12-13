package community

import (
	"bytes"
	"encoding/binary"
	"math"
	"net/http"
	"net/http/httptest"
	"simultrans/core"
	"simultrans/providers/lunapublic"
	"strings"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

func TestLunaCantoneseOutputAndHistoryAudio(t *testing.T) {
	const translated = "早晨，今日天氣好好。"
	floatPCM := make([]byte, 8)
	binary.LittleEndian.PutUint32(floatPCM, math.Float32bits(.25))
	binary.LittleEndian.PutUint32(floatPCM[4:], math.Float32bits(-.25))
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ws, err := (&websocket.Upgrader{}).Upgrade(w, r, nil)
		if err != nil {
			t.Error(err)
			return
		}
		defer ws.Close()
		_ = ws.SetReadDeadline(time.Now().Add(3 * time.Second))
		_ = ws.SetWriteDeadline(time.Now().Add(3 * time.Second))
		var start struct {
			Action string
			Source string `json:"source_lang"`
			Target string `json:"target_lang"`
			TTS    bool   `json:"enable_tts"`
		}
		if err := ws.ReadJSON(&start); err != nil || start.Action != "start" || start.Source != "zh" || start.Target != "yue" || !start.TTS {
			t.Errorf("unexpected Luna start request: %+v %v", start, err)
			return
		}
		write := func(payload any) bool {
			if err := ws.WriteJSON(payload); err != nil {
				t.Error(err)
				return false
			}
			return true
		}
		if !write(map[string]string{"type": "started"}) {
			return
		}
		kind, input, err := ws.ReadMessage()
		if err != nil || kind != websocket.BinaryMessage || !bytes.Equal(input, []byte{1, 0, 2, 0}) {
			t.Errorf("unexpected input audio: %d %q %v", kind, input, err)
			return
		}
		var stop map[string]string
		if err := ws.ReadJSON(&stop); err != nil || stop["action"] != "finish" {
			t.Errorf("unexpected finish: %+v %v", stop, err)
			return
		}
		if !write(map[string]string{"type": "translation", "text": translated}) ||
			!write(map[string]any{"type": "speech", "audio": map[string]any{"encoding": "pcm_f32le", "sample_rate": 24000, "samples": 2}}) {
			return
		}
		if err := ws.WriteMessage(websocket.BinaryMessage, floatPCM); err != nil {
			t.Error(err)
			return
		}
		if write(map[string]string{"type": "translation_complete"}) {
			write(map[string]string{"type": "completed"})
		}
	}))
	defer upstream.Close()

	app := testApp(t, t.TempDir())
	app.providers["luna"] = lunapublic.Adapter{APIKey: "fixture", Endpoint: "ws" + strings.TrimPrefix(upstream.URL, "http")}
	app.providers["aliyun"] = completionTestProvider{}
	server := httptest.NewServer(app)
	defer server.Close()
	token := app.issueToken()

	for _, provider := range []string{"demo", "aliyun", "luna"} {
		t.Run(provider, func(t *testing.T) {
			status, ticket := request(t, app, "POST", "/api/consumer/ws/session", token, map[string]string{"provider": provider})
			if status != http.StatusOK {
				t.Fatalf("session preflight: %d %+v", status, ticket)
			}
			ws, _, err := websocket.DefaultDialer.Dial("ws"+strings.TrimPrefix(server.URL, "http")+"/ws/translate", nil)
			if err != nil {
				t.Fatal(err)
			}
			defer ws.Close()
			_ = ws.SetReadDeadline(time.Now().Add(5 * time.Second))
			if err := ws.WriteJSON(map[string]any{
				"type": "start", "provider": provider, "sessionId": ticket["sessionId"], "ticket": ticket["ticket"],
				"sourceLanguage": "zh", "targetLanguages": []string{"yue"},
			}); err != nil {
				t.Fatal(err)
			}
			var event core.Event
			if err := ws.ReadJSON(&event); err != nil {
				t.Fatal(err)
			}
			if provider != "luna" {
				if event.Type != "error" || event.Error != "Invalid target language" {
					t.Fatalf("non-Luna provider admitted Cantonese output: %+v", event)
				}
				return
			}
			if event.Type != "session_started" {
				t.Fatalf("unexpected start event: %+v", event)
			}
			if err := ws.WriteMessage(websocket.BinaryMessage, []byte{1, 0, 2, 0}); err != nil {
				t.Fatal(err)
			}
			if err := ws.WriteJSON(map[string]string{"type": "stop"}); err != nil {
				t.Fatal(err)
			}
			var text string
			var audio bool
			for {
				var event core.Event
				if err := ws.ReadJSON(&event); err != nil {
					t.Fatal(err)
				}
				switch event.Type {
				case "error":
					t.Fatalf("Cantonese session error: %+v", event)
				case "translation_done":
					text = event.Text
				case "audio":
					audio = event.TargetLanguage == "yue" && event.Audio != ""
				}
				if event.State == "finished" {
					break
				}
			}
			if text != translated || !audio {
				t.Fatalf("translated text=%q, Cantonese audio=%t", text, audio)
			}

			status, record := request(t, app, "POST", "/api/consumer/history", token, map[string]any{
				"sessionId": ticket["sessionId"], "targetLanguage": "yue", "translationText": text,
			})
			if status != http.StatusCreated {
				t.Fatalf("save history: %d %+v", status, record)
			}
			// Both the language-specific URL and the older primary-output alias must replay the same WAV.
			want := wav([]byte{0, 32, 0, 224}, 24000)
			for _, kind := range []string{"output-yue", "output"} {
				w := httptest.NewRecorder()
				r := httptest.NewRequest("GET", "/api/consumer/history/"+record["id"].(string)+"/audio/"+kind, nil)
				r.Header.Set("Authorization", "Bearer "+token)
				app.ServeHTTP(w, r)
				if w.Code != http.StatusOK || w.Header().Get("Content-Type") != "audio/wav" || !bytes.Equal(w.Body.Bytes(), want) {
					t.Fatalf("%s replay: status=%d headers=%v bytes=%d", kind, w.Code, w.Header(), w.Body.Len())
				}
			}
		})
	}
}
