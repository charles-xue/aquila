package community

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"simultrans/core"
	"simultrans/providers/lunapublic"
	"strings"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

func request(t *testing.T, a *App, method, path, token string, body any) (int, map[string]any) {
	t.Helper()
	b, _ := json.Marshal(body)
	r := httptest.NewRequest(method, path, bytes.NewReader(b))
	if token != "" {
		r.Header.Set("Authorization", "Bearer "+token)
	}
	w := httptest.NewRecorder()
	a.ServeHTTP(w, r)
	var result map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &result)
	return w.Code, result
}
func testApp(t *testing.T, dir string) *App {
	t.Helper()
	a, err := New(Config{DataDir: dir, Password: "a-long-deployment-test-password", Demo: true})
	if err != nil {
		t.Fatal(err)
	}
	return a
}
func TestLunaDeploymentOptions(t *testing.T) {
	t.Setenv("DEMO_MODE", "false")
	t.Setenv("DATA_DIR", t.TempDir())
	t.Setenv("ADMIN_PASSWORD", "ephemeral-test-password")
	t.Setenv("LUNA_ENABLE_VAD", "")
	t.Setenv("LUNA_HOTWORDS", "")
	cfg := FromEnv()
	app, err := New(cfg)
	if err != nil {
		t.Fatal(err)
	}
	provider := app.providers["luna"].(lunapublic.Adapter)
	if provider.EnableVAD || len(provider.Hotwords) != 0 {
		t.Fatal("Luna must default to VAD off and standard translation")
	}

	t.Setenv("LUNA_ENABLE_VAD", "true")
	t.Setenv("LUNA_HOTWORDS", `[{"source":"西湖","target":"West Lake"}]`)
	app, err = New(FromEnv())
	if err != nil {
		t.Fatal(err)
	}
	provider = app.providers["luna"].(lunapublic.Adapter)
	if !provider.EnableVAD || len(provider.Hotwords) != 1 || provider.Hotwords[0].Target != "West Lake" {
		t.Fatal("Luna deployment options did not reach the adapter")
	}

	t.Setenv("LUNA_HOTWORDS", "null")
	if _, err := New(FromEnv()); err == nil || !strings.Contains(err.Error(), "LUNA_HOTWORDS") {
		t.Fatalf("invalid structured hotwords must be reported: %v", err)
	}
}

func TestOwnershipPersistenceAndSnapshotRevocation(t *testing.T) {
	dir := t.TempDir()
	a := testApp(t, dir)
	if status, _ := request(t, a, "GET", "/api/consumer/history", "", nil); status != 401 {
		t.Fatal("history allowed without authentication")
	}
	if status, _ := request(t, a, "GET", "/api/admin/storage-audit", a.issueToken(), nil); status != 404 {
		t.Fatal("internal admin route exposed")
	}
	if status, _ := request(t, a, "POST", "/api/community/login", "", map[string]string{"password": "wrong"}); status != 401 {
		t.Fatal("accepted wrong password")
	}
	status, login := request(t, a, "POST", "/api/community/login", "", map[string]string{"password": "a-long-deployment-test-password"})
	if status != 200 {
		t.Fatal("login failed")
	}
	token := login["accessToken"].(string)
	sid := "cs-" + strings.Repeat("a", 48)
	record := map[string]any{"sessionId": sid, "sourceLanguage": "zh", "targetLanguage": "en", "sourceText": "测试原文", "translationText": "Test translation", "units": []any{}, "devices": map[string]string{"private": "must not be shared"}}
	status, rec := request(t, a, "POST", "/api/consumer/history", token, record)
	if status != 201 {
		t.Fatal(status, rec)
	}
	id := rec["id"].(string)
	status, share := request(t, a, "POST", "/api/consumer/shares", token, map[string]any{"historyId": id, "ttlDays": 1})
	if status != 201 {
		t.Fatal(status, share)
	}
	shareToken := share["token"].(string)
	record["translationText"] = "Updated private record"
	_, _ = request(t, a, "POST", "/api/consumer/history", token, record)
	status, shared := request(t, a, "GET", "/api/shares/"+shareToken, "", nil)
	if status != 200 {
		t.Fatal(status, shared)
	}
	snapshot := shared["record"].(map[string]any)
	if snapshot["translationText"] != "Test translation" || snapshot["devices"] != nil {
		t.Fatal("share was not a private-data-filtered snapshot")
	}
	a = testApp(t, dir)
	if status, _ = request(t, a, "GET", "/api/consumer/history/"+id, token, nil); status != 200 {
		t.Fatal("record/signing key did not survive restart")
	}
	status, _ = request(t, a, "GET", "/api/shares/"+shareToken, "", nil)
	if status != 200 {
		t.Fatal("share did not persist")
	}
	_, _ = request(t, a, "DELETE", "/api/consumer/shares/"+shareToken, token, nil)
	a = testApp(t, dir)
	if status, _ = request(t, a, "GET", "/api/shares/"+shareToken, "", nil); status != 410 {
		t.Fatal("revoked share survived restart")
	}
	audioDir := filepath.Join(dir, "audio", sid)
	_ = os.MkdirAll(audioDir, 0700)
	_ = os.WriteFile(filepath.Join(audioDir, "input.wav"), wav(make([]byte, 3200), 16000), 0600)
	_, _ = request(t, a, "DELETE", "/api/consumer/history/"+id, token, nil)
	if _, err := os.Stat(audioDir); !os.IsNotExist(err) {
		t.Fatal("deleted history retained its audio")
	}
}
func TestHistoryCheckpointPreservesFinalRecord(t *testing.T) {
	for _, reason := range []string{"client_stopped", "session_time_limit", "client_error"} {
		t.Run(reason, func(t *testing.T) {
			dir := t.TempDir()
			app := testApp(t, dir)
			token := app.issueToken()
			const path = "/api/consumer/history"
			const sessionID = "checkpoint-test-session"
			checkpoint := map[string]any{
				"sessionId": sessionID, "completionReason": "client_checkpoint",
				"sourceLanguage": "en", "targetLanguage": "zh",
				"translationText": "Partial translation", "abnormalExit": true,
			}
			status, draft := request(t, app, "POST", path, token, checkpoint)
			if status != http.StatusCreated {
				t.Fatalf("initial checkpoint failed: status=%d, result=%v", status, draft)
			}

			status, final := request(t, app, "POST", path, token, map[string]any{
				"sessionId": sessionID, "completionReason": reason,
				"sourceLanguage": "zh", "targetLanguage": "en",
				"translationText": "Final translation", "abnormalExit": reason == "client_error",
			})
			if status != http.StatusCreated || final["id"] != draft["id"] ||
				final["createdAt"] != draft["createdAt"] || final["completionReason"] != reason {
				t.Fatalf("final save did not replace checkpoint: status=%d, result=%v", status, final)
			}

			status, replay := request(t, app, "POST", path, token, checkpoint)
			if status != http.StatusCreated || !reflect.DeepEqual(final, replay) {
				t.Fatalf("late checkpoint changed final record: status=%d, result=%v", status, replay)
			}

			reopened := testApp(t, dir)
			status, stored := request(t, reopened, "GET", path+"/"+final["id"].(string), token, nil)
			delete(stored, "share")
			if status != http.StatusOK || !reflect.DeepEqual(final, stored) {
				t.Fatalf("final record did not survive restart: status=%d, result=%v", status, stored)
			}
		})
	}
}

func TestHistoryUsesRecordingStart(t *testing.T) {
	app := testApp(t, t.TempDir())
	token := app.issueToken()
	const path = "/api/consumer/history"
	const start = "2026-01-01T12:00:00Z"
	const later = "2026-01-01T12:00:00.2Z"
	post := func(sid, startedAt string) map[string]any {
		t.Helper()
		status, record := request(t, app, "POST", path, token, map[string]any{
			"sessionId": sid, "settings": map[string]string{"startedAt": startedAt},
		})
		if status != http.StatusCreated {
			t.Fatalf("save history: %d %v", status, record)
		}
		return record
	}
	laterRecord := post("later", later)
	earlierRecord := post("earlier", start)
	if laterRecord["createdAt"] != later || earlierRecord["createdAt"] != start {
		t.Fatalf("history did not keep the recording timestamps: %v %v", laterRecord, earlierRecord)
	}
	if replay := post("earlier", later); replay["id"] != earlierRecord["id"] || replay["createdAt"] != start {
		t.Fatalf("a later checkpoint changed the start: %v", replay)
	}
	_, listing := request(t, app, "GET", path, token, nil)
	records := listing["records"].([]any)
	if records[0].(map[string]any)["id"] != laterRecord["id"] {
		t.Fatalf("history sorted by save order instead of start time: %v", records)
	}
	fallback := post("legacy", "invalid")
	future := time.Now().Add(time.Hour).UTC().Format(time.RFC3339Nano)
	if historyTime(fallback["createdAt"]).Before(time.Now().Add(-time.Minute)) || post("legacy", future)["createdAt"] != fallback["createdAt"] {
		t.Fatal("invalid or future starts should fall back to the original save time")
	}
}

func TestWebSocketTicketAndDemoAudio(t *testing.T) {
	a := testApp(t, t.TempDir())
	server := httptest.NewServer(a)
	defer server.Close()
	token := a.issueToken()
	_, admitted := request(t, a, "POST", "/api/consumer/ws/session", token, map[string]string{"provider": "demo"})
	sid := admitted["sessionId"].(string)
	ticket := admitted["ticket"].(string)
	connect := func(ticket string) *websocket.Conn {
		t.Helper()
		ws, _, err := websocket.DefaultDialer.Dial("ws"+strings.TrimPrefix(server.URL, "http")+"/ws/translate", nil)
		if err != nil {
			t.Fatal(err)
		}
		_ = ws.SetReadDeadline(time.Now().Add(5 * time.Second))
		_ = ws.WriteJSON(map[string]any{"type": "start", "sessionId": sid, "ticket": ticket, "provider": "demo", "sourceLanguage": "zh", "targetLanguages": []string{"en"}})
		return ws
	}
	ws := connect(ticket)
	defer ws.Close()
	var started map[string]any
	if ws.ReadJSON(&started) != nil || started["type"] != "session_started" {
		t.Fatal("session did not authenticate")
	}
	_ = ws.WriteMessage(websocket.BinaryMessage, make([]byte, 32000))
	_ = ws.WriteJSON(map[string]string{"type": "stop"})
	events := map[string]int{}
	for {
		var event map[string]any
		if err := ws.ReadJSON(&event); err != nil {
			t.Fatal(err)
		}
		kind := event["type"].(string)
		events[kind]++
		if event["state"] == "finished" {
			break
		}
	}
	if events["audio"] != 1 || events["source_done"] != 1 || events["translation_done"] != 1 {
		t.Fatal("demo pipeline incomplete", events)
	}
	reused := connect(ticket)
	defer reused.Close()
	var rejected map[string]any
	if reused.ReadJSON(&rejected) != nil || rejected["type"] != "error" {
		t.Fatal("ticket replay was accepted")
	}
	_, rec := request(t, a, "POST", "/api/consumer/history", token, map[string]any{"sessionId": sid, "targetLanguage": "en"})
	id := rec["id"].(string)
	// A consumer can only retrieve audio referenced by this history record.
	r := httptest.NewRequest("GET", "/api/consumer/history/"+id+"/audio/input?sessionId=../../signing-key", nil)
	r.Header.Set("Authorization", "Bearer "+token)
	w := httptest.NewRecorder()
	a.ServeHTTP(w, r)
	if w.Code != 404 {
		t.Fatal("audio traversal accepted")
	}
	path := filepath.Join(a.cfg.DataDir, "audio", sid, "input.wav")
	for i := 0; i < 50; i++ {
		if _, err := os.Stat(path); err == nil {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	b, err := os.ReadFile(path)
	if err != nil || len(b) != 32044 || string(b[:4]) != "RIFF" {
		t.Fatal("input replay WAV was not persisted")
	}
}
func TestCrossOriginAndTamperedToken(t *testing.T) {
	a := testApp(t, t.TempDir())
	r := httptest.NewRequest("POST", "http://workspace.example/api/community/login", strings.NewReader(`{}`))
	r.Header.Set("Origin", "https://evil.example")
	w := httptest.NewRecorder()
	a.ServeHTTP(w, r)
	if w.Code != 403 {
		t.Fatal("cross-origin request accepted")
	}
	if a.validToken(a.issueToken() + "x") {
		t.Fatal("tampered token accepted")
	}
}
func TestEmbeddingContractDoesNotLeakCredential(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer fake-test-key" {
			t.Error("missing credential")
		}
		b, _ := io.ReadAll(r.Body)
		if !bytes.Contains(b, []byte("text-embedding-v4")) {
			t.Error("wrong embedding model")
		}
		respond(w, 200, map[string]any{"data": []any{map[string]any{"index": 1, "embedding": []float64{1, 0}}, map[string]any{"index": 0, "embedding": []float64{1, 0}}}})
	}))
	defer server.Close()
	score, err := embeddingSimilarity(t.Context(), server.URL, "fake-test-key", "source", "target")
	if err != nil || score != 1 {
		t.Fatal(score, err)
	}
}

type completionTestProvider struct{ asr bool }

func (p completionTestProvider) Name() string { return "completion-test" }
func (p completionTestProvider) Ready() bool  { return true }
func (p completionTestProvider) Run(ctx context.Context, cfg core.SessionConfig, input <-chan []byte, out chan<- core.Event) error {
	for range input {
	}
	if p.asr {
		time.Sleep(30 * time.Millisecond)
		out <- core.Event{Type: "source_done", Text: "the final source sentence"}
	} else {
		out <- core.Event{Type: "translation_done", Text: "final translation"}
		out <- core.Event{Type: "translation_complete"}
	}
	return nil
}
func TestComposedStreamWaitsForFinalASR(t *testing.T) {
	a := testApp(t, t.TempDir())
	a.providers["luna"] = completionTestProvider{}
	a.asr = completionTestProvider{asr: true}
	_, pre := request(t, a, "POST", "/api/consumer/ws/session", a.issueToken(), map[string]string{"provider": "luna"})
	server := httptest.NewServer(a)
	defer server.Close()
	ws, _, err := websocket.DefaultDialer.Dial("ws"+strings.TrimPrefix(server.URL, "http")+"/ws/translate", nil)
	if err != nil {
		t.Fatal(err)
	}
	defer ws.Close()
	ws.SetReadDeadline(time.Now().Add(3 * time.Second))
	ws.WriteJSON(map[string]any{"type": "start", "provider": "luna", "sessionId": pre["sessionId"], "ticket": pre["ticket"], "sourceLanguage": "zh", "targetLanguages": []string{"en"}})
	ws.WriteJSON(map[string]string{"type": "stop"})
	sourceSeen := false
	for {
		var e core.Event
		if err := ws.ReadJSON(&e); err != nil {
			t.Fatal(err)
		}
		if e.Type == "source_done" {
			sourceSeen = true
		}
		if e.Type == "translation_complete" {
			t.Fatal("client could close before ASR drains")
		}
		if e.State == "finished" {
			if !sourceSeen {
				t.Fatal("final source lost")
			}
			break
		}
	}
}

func TestSourceLanguagesForProvider(t *testing.T) {
	cases := []struct {
		provider string
		want     []string
	}{
		{"aliyun", []string{"zh", "en", "de", "es", "it", "sv", "fr", "nl", "da"}},
		{"luna", []string{"zh", "en"}},
		{"demo", []string{"zh", "en"}},
		{"unknown", nil},
	}
	for _, tc := range cases {
		t.Run(tc.provider, func(t *testing.T) {
			if got := sourceLanguagesForProvider(tc.provider); !reflect.DeepEqual(got, tc.want) {
				t.Fatalf("sourceLanguagesForProvider(%q) = %#v, want %#v", tc.provider, got, tc.want)
			}
		})
	}
}

type networkFailureProvider struct{}

func (networkFailureProvider) Name() string { return "network-test" }
func (networkFailureProvider) Ready() bool  { return true }
func (networkFailureProvider) Run(_ context.Context, _ core.SessionConfig, _ <-chan []byte, _ chan<- core.Event) error {
	return fmt.Errorf("upstream: %w", &net.OpError{Op: "read", Net: "tcp", Err: io.ErrUnexpectedEOF})
}

func TestCommunityProviderFailures(t *testing.T) {
	for _, sourceOnly := range []bool{false, true} {
		t.Run(fmt.Sprintf("source-only-%t", sourceOnly), func(t *testing.T) {
			app := testApp(t, t.TempDir())
			app.providers["luna"] = networkFailureProvider{}
			if sourceOnly {
				app.providers["luna"] = demoProvider{}
				app.asr = networkFailureProvider{}
			}
			ws := dialCommunityStream(t, app, "luna")
			var event core.Event
			if err := ws.ReadJSON(&event); err != nil {
				t.Fatal(err)
			}
			if !sourceOnly {
				if event.Type != "error" || event.Code != "provider_network_error" || strings.Contains(event.Error, "tcp") {
					t.Fatalf("unexpected client error: %+v", event)
				}
				return
			}
			for event.Type != "asr_error" {
				if err := ws.ReadJSON(&event); err != nil {
					t.Fatal(err)
				}
			}
			if event.Error != "" {
				t.Fatalf("ASR warning exposed the raw error: %s", event.Error)
			}
			for range 70 {
				if err := ws.WriteMessage(websocket.BinaryMessage, make([]byte, 1000)); err != nil {
					t.Fatal(err)
				}
			}
			if err := ws.WriteJSON(map[string]string{"type": "stop"}); err != nil {
				t.Fatal(err)
			}
			translated := false
			for {
				event = core.Event{}
				if err := ws.ReadJSON(&event); err != nil {
					t.Fatal(err)
				}
				translated = translated || event.Type == "translation_done"
				if event.State == "finished" {
					break
				}
				if event.Type == "error" {
					t.Fatalf("recognition failure interrupted translation: %+v", event)
				}
			}
			if !translated {
				t.Fatal("translation did not finish after recognition failed")
			}
		})
	}
}

func TestCommunityStreamCancelWithoutSocketClose(t *testing.T) {
	app := testApp(t, t.TempDir())
	ws := dialCommunityStream(t, app, "demo")
	if err := ws.WriteJSON(map[string]string{"type": "cancel"}); err != nil {
		t.Fatal(err)
	}
	for {
		var event core.Event
		if err := ws.ReadJSON(&event); err != nil {
			if _, ok := err.(*websocket.CloseError); !ok {
				t.Fatalf("cancel did not close the stream: %v", err)
			}
			return
		}
		if event.State == "finished" {
			t.Fatal("cancel was treated as a normal stop")
		}
	}
}

func dialCommunityStream(t *testing.T, app *App, provider string) *websocket.Conn {
	t.Helper()
	server := httptest.NewServer(app)
	t.Cleanup(server.Close)
	_, admitted := request(t, app, "POST", "/api/consumer/ws/session", app.issueToken(), map[string]string{"provider": provider})
	ws, _, err := websocket.DefaultDialer.Dial("ws"+strings.TrimPrefix(server.URL, "http")+"/ws/translate", nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = ws.Close() })
	_ = ws.SetReadDeadline(time.Now().Add(3 * time.Second))
	if err := ws.WriteJSON(map[string]any{"type": "start", "provider": provider, "sessionId": admitted["sessionId"], "ticket": admitted["ticket"], "sourceLanguage": "zh", "targetLanguages": []string{"en"}}); err != nil {
		t.Fatal(err)
	}
	var event core.Event
	if err := ws.ReadJSON(&event); err != nil || event.Type != "session_started" {
		t.Fatalf("start stream: %+v %v", event, err)
	}
	return ws
}
