package gemini

import (
	"context"
	"encoding/base64"
	"math"
	"net/http"
	"net/http/httptest"
	"runtime"
	"strings"
	"sync"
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
	if !a.Ready() || a.Name() != "gemini" {
		t.Fatal("adapter with key should be ready")
	}
	got, err := a.endpointURL()
	if err != nil {
		t.Fatal(err)
	}
	if got != DefaultEndpoint+"?key=fixture-key" {
		t.Fatalf("endpointURL = %q", got)
	}
	if _, err := (Adapter{APIKey: "k", Endpoint: "https://example.com"}).endpointURL(); err == nil {
		t.Fatal("expected invalid endpoint error")
	}
}

func TestSetupPayload(t *testing.T) {
	a := Adapter{APIKey: "fixture-key", Model: "models/custom-live"}
	setup := a.setupPayload(core.SessionConfig{SourceLanguage: "en", TargetLanguage: "zh"})["setup"].(map[string]any)
	if setup["model"] != "models/custom-live" {
		t.Fatalf("model = %v", setup["model"])
	}
	for _, key := range []string{"inputAudioTranscription", "outputAudioTranscription"} {
		if _, ok := setup[key]; !ok {
			t.Fatalf("setup missing top-level %s", key)
		}
	}
	generation := setup["generationConfig"].(map[string]any)
	if _, nested := generation["inputAudioTranscription"]; nested {
		t.Fatal("transcription config must not be nested in generationConfig")
	}
	if _, ok := generation["speechConfig"]; ok {
		t.Fatal("speechConfig should be omitted without a configured voice")
	}
	translation := generation["translationConfig"].(map[string]any)
	if translation["targetLanguageCode"] != "zh-Hans" || translation["echoTargetLanguage"] != false {
		t.Fatalf("translationConfig = %v", translation)
	}

	voiced := Adapter{APIKey: "k", Voice: "Kore"}.setupPayload(core.SessionConfig{TargetLanguage: "ja"})["setup"].(map[string]any)
	speech := voiced["generationConfig"].(map[string]any)["speechConfig"].(map[string]any)
	voice := speech["voiceConfig"].(map[string]any)["prebuiltVoiceConfig"].(map[string]any)["voiceName"]
	if voice != "Kore" {
		t.Fatalf("voiceName = %v", voice)
	}
	if got := (Adapter{Voice: "bad voice!"}).effectiveVoice(); got != "" {
		t.Fatalf("invalid voice accepted: %q", got)
	}
}

func TestStreamNormalizer(t *testing.T) {
	n := &streamNormalizer{}
	evs := n.normalize(map[string]any{"setupComplete": map[string]any{}})
	if len(evs) != 2 || evs[0].State != "ready" || evs[1].Type != "audio_config" || evs[1].SampleRate != 24000 {
		t.Fatalf("setupComplete: %+v", evs)
	}
	evs = n.normalize(map[string]any{"serverContent": map[string]any{
		"inputTranscription":  map[string]any{"text": "Hello "},
		"outputTranscription": map[string]any{"text": "你好"},
	}})
	if len(evs) != 2 || evs[0].Type != "source_update" || evs[0].Text != "Hello" || evs[1].Type != "translation_update" || evs[1].Text != "你好" {
		t.Fatalf("updates: %+v", evs)
	}
	audio := base64.StdEncoding.EncodeToString(make([]byte, 480))
	evs = n.normalize(map[string]any{"serverContent": map[string]any{"modelTurn": map[string]any{"parts": []any{
		map[string]any{"inlineData": map[string]any{"mimeType": "audio/pcm;rate=24000", "data": audio}},
		map[string]any{"text": "ignored"},
	}}}})
	if len(evs) != 1 || evs[0].Type != "audio" || evs[0].Audio != audio || evs[0].AudioDurationMs == nil || math.Abs(*evs[0].AudioDurationMs-10) > 0.01 {
		t.Fatalf("audio: %+v", evs)
	}
	evs = n.normalize(map[string]any{"serverContent": map[string]any{"turnComplete": true}})
	if len(evs) != 2 || evs[0].Type != "source_done" || evs[0].Text != "Hello" || evs[1].Type != "translation_done" || evs[1].Text != "你好" || n.pending {
		t.Fatalf("turnComplete: %+v", evs)
	}
	if evs = n.normalize(map[string]any{"goAway": map[string]any{"timeLeft": "10s"}}); len(evs) != 0 {
		t.Fatalf("goAway should be ignored: %+v", evs)
	}

	textOnly := &streamNormalizer{textOnly: true}
	if evs := textOnly.normalize(map[string]any{"serverContent": map[string]any{"modelTurn": map[string]any{"parts": []any{
		map[string]any{"inlineData": map[string]any{"mimeType": "audio/pcm;rate=24000", "data": audio}},
	}}}}); len(evs) != 0 {
		t.Fatalf("text-only should drop audio: %+v", evs)
	}
}

func TestAdapterRunEndToEndMock(t *testing.T) {
	var mu sync.Mutex
	var gotKey string
	var audioBytes int
	var gotEnd bool

	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		gotKey = r.URL.Query().Get("key")
		mu.Unlock()
		ws, err := (&websocket.Upgrader{}).Upgrade(w, r, nil)
		if err != nil {
			t.Error(err)
			return
		}
		defer ws.Close()
		_ = ws.SetReadDeadline(time.Now().Add(5 * time.Second))

		var setup map[string]any
		if err := ws.ReadJSON(&setup); err != nil || setup["setup"] == nil {
			t.Errorf("expected setup, got %+v (%v)", setup, err)
			return
		}
		_ = ws.WriteJSON(map[string]any{"setupComplete": map[string]any{}})
		for {
			var msg map[string]any
			if err := ws.ReadJSON(&msg); err != nil {
				return
			}
			input := msg["realtimeInput"].(map[string]any)
			if a, ok := input["audio"].(map[string]any); ok {
				if a["mimeType"] != "audio/pcm;rate=16000" {
					t.Errorf("mimeType = %v", a["mimeType"])
				}
				raw, _ := base64.StdEncoding.DecodeString(a["data"].(string))
				mu.Lock()
				audioBytes += len(raw)
				mu.Unlock()
				continue
			}
			if input["audioStreamEnd"] == true {
				mu.Lock()
				gotEnd = true
				mu.Unlock()
				for _, content := range []map[string]any{
					{"inputTranscription": map[string]any{"text": "Good morning."}},
					{"outputTranscription": map[string]any{"text": "早上好。"}},
					{"modelTurn": map[string]any{"parts": []any{map[string]any{"inlineData": map[string]any{"mimeType": "audio/pcm;rate=24000", "data": "AQACAA=="}}}}},
					{"turnComplete": true},
				} {
					if err := ws.WriteJSON(map[string]any{"serverContent": content}); err != nil {
						return
					}
				}
				_ = ws.WriteMessage(websocket.CloseMessage, websocket.FormatCloseMessage(websocket.CloseNormalClosure, ""))
				return
			}
		}
	}))
	defer upstream.Close()

	adapter := Adapter{APIKey: "fixture-key", Endpoint: "ws" + strings.TrimPrefix(upstream.URL, "http")}
	audio := make(chan []byte, 4)
	events := make(chan core.Event, 32)
	audio <- make([]byte, 5120)
	close(audio)

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := adapter.Run(ctx, core.SessionConfig{SourceLanguage: "en", TargetLanguage: "zh"}, audio, events); err != nil {
		t.Fatalf("Run failed: %v", err)
	}
	close(events)

	mu.Lock()
	if gotKey != "fixture-key" || audioBytes != 5120 || !gotEnd {
		t.Fatalf("key=%q audioBytes=%d end=%v", gotKey, audioBytes, gotEnd)
	}
	mu.Unlock()

	seen := map[string]bool{}
	for ev := range events {
		switch ev.Type {
		case "error":
			t.Fatalf("unexpected error event: %+v", ev)
		case "audio_config":
			seen["audio_config"] = ev.SampleRate == 24000
		case "state":
			seen[ev.State] = true
		case "source_done":
			seen[ev.Type] = ev.Text == "Good morning."
		case "translation_done":
			seen[ev.Type] = ev.Text == "早上好。"
		case "audio":
			seen[ev.Type] = ev.Audio == "AQACAA=="
		}
	}
	for _, key := range []string{"connected", "ready", "audio_config", "source_done", "translation_done", "audio", "finished"} {
		if !seen[key] {
			t.Fatalf("missing event %s: %v", key, seen)
		}
	}
}

func TestAdapterRunReportsServerError(t *testing.T) {
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ws, err := (&websocket.Upgrader{}).Upgrade(w, r, nil)
		if err != nil {
			return
		}
		defer ws.Close()
		var setup map[string]any
		_ = ws.ReadJSON(&setup)
		_ = ws.WriteJSON(map[string]any{"error": map[string]any{"message": "invalid setup"}})
	}))
	defer upstream.Close()

	adapter := Adapter{APIKey: "fixture-key", Endpoint: "ws" + strings.TrimPrefix(upstream.URL, "http")}
	events := make(chan core.Event, 8)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	err := adapter.Run(ctx, core.SessionConfig{TargetLanguage: "en"}, make(chan []byte), events)
	if err == nil || !strings.Contains(err.Error(), "invalid setup") {
		t.Fatalf("err = %v", err)
	}
	if strings.Contains(err.Error(), "fixture-key") {
		t.Fatal("error leaks API key")
	}
}

// --- regression tests for review findings ---

func contentMsg(content map[string]any) map[string]any {
	return map[string]any{"serverContent": content}
}

func TestGenerationCompleteIsNotTurnBoundary(t *testing.T) {
	n := &streamNormalizer{}
	n.normalize(contentMsg(map[string]any{"outputTranscription": map[string]any{"text": "你好"}}))
	if evs := n.normalize(contentMsg(map[string]any{"generationComplete": true})); len(evs) != 0 || !n.pending {
		t.Fatalf("generationComplete must not flush or clear pending: %+v pending=%v", evs, n.pending)
	}
	// Late input transcription between generationComplete and turnComplete stays in the same segment.
	n.normalize(contentMsg(map[string]any{"inputTranscription": map[string]any{"text": "Hello"}}))
	evs := n.normalize(contentMsg(map[string]any{"turnComplete": true}))
	if len(evs) != 2 || evs[0].SegmentID != "gemini-0" || evs[1].SegmentID != "gemini-0" || n.pending {
		t.Fatalf("turnComplete: %+v", evs)
	}
}

func TestSegmentIDsHaveNoGaps(t *testing.T) {
	n := &streamNormalizer{}
	n.normalize(contentMsg(map[string]any{"turnComplete": true})) // empty turn
	n.normalize(contentMsg(map[string]any{"interrupted": true}))  // empty interrupt
	n.normalize(contentMsg(map[string]any{"outputTranscription": map[string]any{"text": "a"}}))
	evs := n.normalize(contentMsg(map[string]any{"interrupted": true}))
	if len(evs) != 1 || evs[0].SegmentID != "gemini-0" {
		t.Fatalf("interrupted: %+v", evs)
	}
	n.normalize(contentMsg(map[string]any{"outputTranscription": map[string]any{"text": "b"}}))
	evs = n.normalize(contentMsg(map[string]any{"turnComplete": true}))
	if len(evs) != 1 || evs[0].SegmentID != "gemini-1" {
		t.Fatalf("turnComplete: %+v", evs)
	}
}

func TestJoinTranscriptKana(t *testing.T) {
	if got := joinTranscript("こんにちは。", "元気です"); got != "こんにちは。元気です" {
		t.Fatalf("got %q", got)
	}
	if got := joinTranscript("ありがとう", "ございます"); got != "ありがとうございます" {
		t.Fatalf("got %q", got)
	}
}

func TestEndpointRejectsRemoteCleartext(t *testing.T) {
	for _, ep := range []string{"ws://example.com/x", "ws://10.0.0.5/x"} {
		if _, err := (Adapter{APIKey: "k", Endpoint: ep}).endpointURL(); err == nil {
			t.Fatalf("%s should be rejected", ep)
		}
	}
	for _, ep := range []string{"ws://127.0.0.1:1/x", "ws://localhost/x", "ws://[::1]:1/x", "wss://example.com/x"} {
		if _, err := (Adapter{APIKey: "k", Endpoint: ep}).endpointURL(); err != nil {
			t.Fatalf("%s rejected: %v", ep, err)
		}
	}
}

func TestInvalidVoiceIsAnError(t *testing.T) {
	err := Adapter{APIKey: "k", Voice: "bad voice!"}.Run(context.Background(), core.SessionConfig{}, nil, nil)
	if err == nil || !strings.Contains(err.Error(), "GEMINI_LIVE_VOICE") {
		t.Fatalf("err = %v", err)
	}
}

func TestRedact(t *testing.T) {
	a := Adapter{APIKey: "se cret&"}
	got := a.redact("bad wss://h/?key=se+cret%26 and se cret& end")
	if strings.Contains(got, "se cret") || strings.Contains(got, "se+cret") {
		t.Fatalf("redact = %q", got)
	}
}

func TestHandshakeRejectionDoesNotLeakKey(t *testing.T) {
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "denied for "+r.URL.RawQuery, http.StatusForbidden)
	}))
	defer upstream.Close()
	adapter := Adapter{APIKey: "fixture-key", Endpoint: "ws" + strings.TrimPrefix(upstream.URL, "http")}
	err := adapter.Run(context.Background(), core.SessionConfig{}, make(chan []byte), make(chan core.Event, 4))
	if err == nil || !strings.Contains(err.Error(), "403") || strings.Contains(err.Error(), "fixture-key") {
		t.Fatalf("err = %v", err)
	}
	// Unreachable endpoint: dial error text must not echo the URL either.
	adapter.Endpoint = "ws://127.0.0.1:1/x"
	err = adapter.Run(context.Background(), core.SessionConfig{}, make(chan []byte), make(chan core.Event, 4))
	if err == nil || strings.Contains(err.Error(), "fixture-key") {
		t.Fatalf("err = %v", err)
	}
}

// mockServer starts an upstream that completes setup and then runs script(ws) after the
// client sends audioStreamEnd. It records whether audio arrived before setupComplete.
func mockServer(t *testing.T, early *atomicBool, script func(ws *websocket.Conn)) *httptest.Server {
	t.Helper()
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ws, err := (&websocket.Upgrader{}).Upgrade(w, r, nil)
		if err != nil {
			return
		}
		defer ws.Close()
		_ = ws.SetReadDeadline(time.Now().Add(10 * time.Second))
		var setup map[string]any
		if err := ws.ReadJSON(&setup); err != nil {
			return
		}
		// Anything the client sends before setupComplete is a protocol violation.
		var setupSent atomicBool
		setupDone := make(chan struct{})
		go func() {
			defer close(setupDone)
			time.Sleep(300 * time.Millisecond)
			setupSent.set()
			_ = ws.WriteJSON(map[string]any{"setupComplete": map[string]any{}})
		}()
		for {
			var msg map[string]any
			if err := ws.ReadJSON(&msg); err != nil {
				return
			}
			if !setupSent.get() {
				early.set()
			}
			<-setupDone // orders the script's writes after the setupComplete write
			if in, _ := msg["realtimeInput"].(map[string]any); in != nil && in["audioStreamEnd"] == true {
				script(ws)
				return
			}
		}
	}))
}

type atomicBool struct {
	mu sync.Mutex
	v  bool
}

func (b *atomicBool) set()      { b.mu.Lock(); b.v = true; b.mu.Unlock() }
func (b *atomicBool) get() bool { b.mu.Lock(); defer b.mu.Unlock(); return b.v }

func runAdapter(t *testing.T, srv *httptest.Server, events chan core.Event) error {
	t.Helper()
	return runAdapterWith(t, srv, events, 300*time.Millisecond, 300*time.Millisecond, 0)
}

func runAdapterWith(t *testing.T, srv *httptest.Server, events chan core.Event, idle, grace, maxDrain time.Duration) error {
	t.Helper()
	audio := make(chan []byte, 1)
	audio <- make([]byte, 640)
	close(audio)
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	return Adapter{APIKey: "fixture-key", Endpoint: "ws" + strings.TrimPrefix(srv.URL, "http"), DrainIdleTimeout: idle, DrainGraceTimeout: grace, DrainMaxTimeout: maxDrain}.
		Run(ctx, core.SessionConfig{TargetLanguage: "zh"}, audio, events)
}

func TestDrainDoesNotFinishOnGenerationCompleteAndKeepsLateTranscripts(t *testing.T) {
	var early atomicBool
	srv := mockServer(t, &early, func(ws *websocket.Conn) {
		send := func(c map[string]any) { _ = ws.WriteJSON(contentMsg(c)) }
		send(map[string]any{"outputTranscription": map[string]any{"text": "早上好。"}})
		send(map[string]any{"generationComplete": true})
		time.Sleep(200 * time.Millisecond)
		send(map[string]any{"inputTranscription": map[string]any{"text": "Good morning."}})
		send(map[string]any{"turnComplete": true})
		// Keep the connection open: Run must close it itself after the drain.
		time.Sleep(2 * time.Second)
	})
	defer srv.Close()
	events := make(chan core.Event, 64)
	if err := runAdapter(t, srv, events); err != nil {
		t.Fatal(err)
	}
	close(events) // must not race with any late send from the reader (-race / panic)
	if early.get() {
		t.Fatal("client sent data before setupComplete")
	}
	var order []string
	done := map[string]string{}
	for ev := range events {
		order = append(order, ev.Type+ev.State)
		if ev.Type == "source_done" || ev.Type == "translation_done" {
			done[ev.Type] = ev.SegmentID + ":" + ev.Text
		}
	}
	if done["source_done"] != "gemini-0:Good morning." || done["translation_done"] != "gemini-0:早上好。" {
		t.Fatalf("done = %v", done)
	}
	if len(order) < 4 || order[0] != "stateconnected" || order[1] != "stateready" || order[2] != "audio_config" || order[len(order)-1] != "statefinished" {
		t.Fatalf("event order = %v", order)
	}
}

func TestDrainFlushesDraftsWhenTurnNeverCompletes(t *testing.T) {
	var early atomicBool
	srv := mockServer(t, &early, func(ws *websocket.Conn) {
		// Input transcript only (no generation pending): idle drain ends, drafts must be flushed.
		_ = ws.WriteJSON(contentMsg(map[string]any{"inputTranscription": map[string]any{"text": "tail"}}))
		time.Sleep(2 * time.Second)
	})
	defer srv.Close()
	events := make(chan core.Event, 64)
	if err := runAdapter(t, srv, events); err != nil {
		t.Fatal(err)
	}
	close(events)
	var got string
	for ev := range events {
		if ev.Type == "source_done" {
			got = ev.Text
		}
	}
	if got != "tail" {
		t.Fatalf("source_done = %q", got)
	}
}

func TestDrainPropagatesAbnormalClose(t *testing.T) {
	var early atomicBool
	srv := mockServer(t, &early, func(ws *websocket.Conn) {
		_ = ws.WriteJSON(contentMsg(map[string]any{"outputTranscription": map[string]any{"text": "partial"}}))
		_ = ws.WriteMessage(websocket.CloseMessage, websocket.FormatCloseMessage(websocket.CloseInternalServerErr, "boom"))
	})
	defer srv.Close()
	events := make(chan core.Event, 64)
	err := runAdapter(t, srv, events)
	close(events)
	if err == nil || !strings.Contains(err.Error(), "boom") {
		t.Fatalf("err = %v", err)
	}
	for ev := range events {
		if ev.State == "finished" {
			t.Fatal("finished emitted after abnormal close")
		}
	}
}

func TestDrainPropagatesAbruptDisconnect(t *testing.T) {
	var early atomicBool
	srv := mockServer(t, &early, func(ws *websocket.Conn) {
		_ = ws.UnderlyingConn().Close()
	})
	defer srv.Close()
	events := make(chan core.Event, 64)
	if err := runAdapter(t, srv, events); err == nil {
		t.Fatal("abrupt disconnect during drain must be an error")
	}
}

func TestServerErrorDuringSessionReportedOnce(t *testing.T) {
	var early atomicBool
	srv := mockServer(t, &early, func(ws *websocket.Conn) {
		_ = ws.WriteJSON(map[string]any{"error": map[string]any{"message": "quota fixture-key exceeded"}})
		time.Sleep(time.Second)
	})
	defer srv.Close()
	events := make(chan core.Event, 64)
	err := runAdapter(t, srv, events)
	close(events)
	if err == nil || !strings.Contains(err.Error(), "quota") || strings.Contains(err.Error(), "fixture-key") {
		t.Fatalf("err = %v", err)
	}
	for ev := range events {
		if ev.Type == "error" {
			t.Fatalf("error must be returned, not also emitted: %+v", ev)
		}
	}
}

func TestRunWaitsForReaderOnCancel(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ws, err := (&websocket.Upgrader{}).Upgrade(w, r, nil)
		if err != nil {
			return
		}
		defer ws.Close()
		var setup map[string]any
		_ = ws.ReadJSON(&setup)
		_ = ws.WriteJSON(map[string]any{"setupComplete": map[string]any{}})
		for i := 0; i < 1000; i++ {
			if ws.WriteJSON(contentMsg(map[string]any{"outputTranscription": map[string]any{"text": "x"}})) != nil {
				return
			}
		}
	}))
	defer srv.Close()
	before := runtime.NumGoroutine()
	events := make(chan core.Event) // unbuffered and never drained: reader blocks on emit
	ctx, cancel := context.WithCancel(context.Background())
	errc := make(chan error, 1)
	go func() {
		errc <- Adapter{APIKey: "k", Endpoint: "ws" + strings.TrimPrefix(srv.URL, "http")}.
			Run(ctx, core.SessionConfig{}, make(chan []byte), events)
	}()
	for ev := range events { // consume "connected", "ready", then stop reading
		if ev.State == "ready" {
			break
		}
	}
	time.Sleep(100 * time.Millisecond)
	cancel()
	select {
	case <-errc:
	case <-time.After(5 * time.Second):
		t.Fatal("Run did not return after cancel")
	}
	close(events) // reader must already be gone; a late send would panic here
	time.Sleep(200 * time.Millisecond)
	if after := runtime.NumGoroutine(); after > before+3 {
		t.Fatalf("goroutines leaked: before=%d after=%d", before, after)
	}
}

// Translation events must be delivered while input audio is still being sent, and a
// second turn must get its own segment.
func TestAdapterStreamsEventsWhileAudioContinues(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ws, err := (&websocket.Upgrader{}).Upgrade(w, r, nil)
		if err != nil {
			return
		}
		defer ws.Close()
		_ = ws.SetReadDeadline(time.Now().Add(5 * time.Second))
		var setup map[string]any
		if ws.ReadJSON(&setup) != nil {
			return
		}
		_ = ws.WriteJSON(map[string]any{"setupComplete": map[string]any{}})
		chunks := 0
		for {
			var msg map[string]any
			if ws.ReadJSON(&msg) != nil {
				return
			}
			input, _ := msg["realtimeInput"].(map[string]any)
			if input["audioStreamEnd"] == true {
				_ = ws.WriteJSON(contentMsg(map[string]any{"turnComplete": true}))
				_ = ws.WriteMessage(websocket.CloseMessage, websocket.FormatCloseMessage(websocket.CloseNormalClosure, ""))
				return
			}
			chunks++
			switch chunks {
			case 1:
				_ = ws.WriteJSON(contentMsg(map[string]any{"outputTranscription": map[string]any{"text": "一"}}))
				_ = ws.WriteJSON(contentMsg(map[string]any{"generationComplete": true}))
				_ = ws.WriteJSON(contentMsg(map[string]any{"inputTranscription": map[string]any{"text": "one"}}))
				_ = ws.WriteJSON(contentMsg(map[string]any{"turnComplete": true}))
			case 2:
				_ = ws.WriteJSON(contentMsg(map[string]any{"outputTranscription": map[string]any{"text": "二"}}))
			}
		}
	}))
	defer srv.Close()

	audio := make(chan []byte)
	events := make(chan core.Event, 64)
	errc := make(chan error, 1)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	go func() {
		errc <- Adapter{APIKey: "k", Endpoint: "ws" + strings.TrimPrefix(srv.URL, "http"), DrainIdleTimeout: 200 * time.Millisecond}.
			Run(ctx, core.SessionConfig{TargetLanguage: "zh"}, audio, events)
	}()
	audio <- make([]byte, 640)
	// The first turn completes while the input stream is still open.
	deadline := time.After(3 * time.Second)
	for first := false; !first; {
		select {
		case ev := <-events:
			first = ev.Type == "translation_done" && ev.SegmentID == "gemini-0" && ev.Text == "一"
		case <-deadline:
			t.Fatal("no translation_done before input ended")
		}
	}
	audio <- make([]byte, 640)
	close(audio)
	if err := <-errc; err != nil {
		t.Fatal(err)
	}
	close(events)
	var second bool
	for ev := range events {
		if ev.Type == "translation_done" && ev.SegmentID == "gemini-1" && ev.SegmentText == "二" {
			second = true
		}
	}
	if !second {
		t.Fatal("second turn not delivered as gemini-1")
	}
}

func TestAdapterSetupTimeout(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ws, err := (&websocket.Upgrader{}).Upgrade(w, r, nil)
		if err != nil {
			return
		}
		defer ws.Close()
		_ = ws.SetReadDeadline(time.Now().Add(3 * time.Second))
		for ws.ReadJSON(&map[string]any{}) == nil { // never answers setup
		}
	}))
	defer srv.Close()
	err := Adapter{APIKey: "k", Endpoint: "ws" + strings.TrimPrefix(srv.URL, "http"), SetupTimeout: 100 * time.Millisecond}.
		Run(context.Background(), core.SessionConfig{}, make(chan []byte), make(chan core.Event, 8))
	if err == nil || !strings.Contains(err.Error(), "setup timed out") {
		t.Fatalf("err = %v", err)
	}
}

func assertNoFinished(t *testing.T, events chan core.Event) {
	t.Helper()
	for ev := range events {
		if ev.State == "finished" {
			t.Fatal("finished emitted for an incomplete generation")
		}
	}
}

func TestDrainNormalCloseWithPendingGenerationIsError(t *testing.T) {
	var early atomicBool
	srv := mockServer(t, &early, func(ws *websocket.Conn) {
		_ = ws.WriteJSON(contentMsg(map[string]any{"outputTranscription": map[string]any{"text": "partial"}}))
		_ = ws.WriteMessage(websocket.CloseMessage, websocket.FormatCloseMessage(websocket.CloseNormalClosure, ""))
	})
	defer srv.Close()
	events := make(chan core.Event, 64)
	err := runAdapter(t, srv, events)
	close(events)
	if err == nil {
		t.Fatal("normal close mid-generation must be an error")
	}
	flushed := false
	for ev := range events {
		if ev.State == "finished" {
			t.Fatal("finished emitted")
		}
		if ev.Type == "translation_done" && ev.Text == "partial" {
			flushed = true
		}
	}
	if !flushed {
		t.Fatal("received partial translation was not flushed")
	}
}

func TestDrainFirstResponseWithinGraceIsNotLost(t *testing.T) {
	var early atomicBool
	srv := mockServer(t, &early, func(ws *websocket.Conn) {
		time.Sleep(600 * time.Millisecond) // later than the idle window, within the grace
		_ = ws.WriteJSON(contentMsg(map[string]any{"outputTranscription": map[string]any{"text": "late"}}))
		_ = ws.WriteJSON(contentMsg(map[string]any{"turnComplete": true}))
		time.Sleep(2 * time.Second)
	})
	defer srv.Close()
	events := make(chan core.Event, 64)
	if err := runAdapterWith(t, srv, events, 200*time.Millisecond, 3*time.Second, 0); err != nil {
		t.Fatal(err)
	}
	close(events)
	got := ""
	for ev := range events {
		if ev.Type == "translation_done" {
			got = ev.Text
		}
	}
	if got != "late" {
		t.Fatalf("translation_done = %q", got)
	}
}

func TestDrainMaxTimeoutWithPendingGenerationIsError(t *testing.T) {
	var early atomicBool
	srv := mockServer(t, &early, func(ws *websocket.Conn) {
		_ = ws.WriteJSON(contentMsg(map[string]any{"outputTranscription": map[string]any{"text": "partial"}}))
		time.Sleep(3 * time.Second) // never completes
	})
	defer srv.Close()
	events := make(chan core.Event, 64)
	err := runAdapterWith(t, srv, events, 100*time.Millisecond, 100*time.Millisecond, 600*time.Millisecond)
	close(events)
	if err == nil || !strings.Contains(err.Error(), "timed out") {
		t.Fatalf("err = %v", err)
	}
	assertNoFinished(t, events)
}

func TestInterruptedKeepsSegmentUntilTurnComplete(t *testing.T) {
	n := &streamNormalizer{}
	n.normalize(contentMsg(map[string]any{"outputTranscription": map[string]any{"text": "a"}}))
	evs := n.normalize(contentMsg(map[string]any{"interrupted": true}))
	if len(evs) != 1 || evs[0].SegmentID != "gemini-0" || n.pending {
		t.Fatalf("interrupted: %+v pending=%v", evs, n.pending)
	}
	// Late input transcription between interrupted and turnComplete stays in the same segment.
	n.normalize(contentMsg(map[string]any{"inputTranscription": map[string]any{"text": "Hello"}}))
	evs = n.normalize(contentMsg(map[string]any{"turnComplete": true}))
	if len(evs) != 1 || evs[0].SegmentID != "gemini-0" {
		t.Fatalf("turnComplete: %+v", evs)
	}
	n.normalize(contentMsg(map[string]any{"outputTranscription": map[string]any{"text": "b"}}))
	evs = n.normalize(contentMsg(map[string]any{"turnComplete": true}))
	if len(evs) != 1 || evs[0].SegmentID != "gemini-1" {
		t.Fatalf("next turn: %+v", evs)
	}
}

func TestMalformedMessageIsSanitizedProtocolError(t *testing.T) {
	var early atomicBool
	srv := mockServer(t, &early, func(ws *websocket.Conn) {
		_ = ws.WriteMessage(websocket.TextMessage, []byte(`{"serverContent": fixture-key`))
		time.Sleep(time.Second)
	})
	defer srv.Close()
	events := make(chan core.Event, 64)
	err := runAdapter(t, srv, events)
	close(events)
	if err == nil || !strings.Contains(err.Error(), "protocol error") || strings.Contains(err.Error(), "fixture-key") {
		t.Fatalf("err = %v", err)
	}
	assertNoFinished(t, events)
}

func TestUnknownFieldsAreTolerated(t *testing.T) {
	n := &streamNormalizer{}
	evs := n.normalize(map[string]any{"usageMetadata": map[string]any{"x": 1}, "serverContent": map[string]any{"futureField": true, "outputTranscription": map[string]any{"text": "ok", "extra": 1}}})
	if len(evs) != 1 || evs[0].Text != "ok" {
		t.Fatalf("%+v", evs)
	}
}

// Audio for turn B is sent while turn A is still generating; A's turnComplete must not
// drop the first-response grace for B.
func TestDrainGraceKeptForOverlappedTurns(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ws, err := (&websocket.Upgrader{}).Upgrade(w, r, nil)
		if err != nil {
			return
		}
		defer ws.Close()
		_ = ws.SetReadDeadline(time.Now().Add(10 * time.Second))
		var setup map[string]any
		if err := ws.ReadJSON(&setup); err != nil {
			return
		}
		_ = ws.WriteJSON(map[string]any{"setupComplete": map[string]any{}})
		audioCount := 0
		for {
			var msg map[string]any
			if err := ws.ReadJSON(&msg); err != nil {
				return
			}
			in, _ := msg["realtimeInput"].(map[string]any)
			switch {
			case in == nil:
			case in["audioStreamEnd"] == true:
				time.Sleep(600 * time.Millisecond) // later than the idle window, within the grace
				_ = ws.WriteJSON(contentMsg(map[string]any{"outputTranscription": map[string]any{"text": "B"}}))
				_ = ws.WriteJSON(contentMsg(map[string]any{"turnComplete": true}))
				time.Sleep(2 * time.Second)
				return
			case in["audio"] != nil:
				audioCount++
				if audioCount == 1 {
					_ = ws.WriteJSON(contentMsg(map[string]any{"outputTranscription": map[string]any{"text": "A"}}))
				} else if audioCount == 2 {
					_ = ws.WriteJSON(contentMsg(map[string]any{"turnComplete": true}))
				}
			}
		}
	}))
	defer srv.Close()

	audio := make(chan []byte)
	go func() {
		audio <- make([]byte, 640)
		time.Sleep(100 * time.Millisecond)
		audio <- make([]byte, 640) // sent while A is generating
		time.Sleep(200 * time.Millisecond)
		close(audio)
	}()
	events := make(chan core.Event, 64)
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	err := Adapter{APIKey: "fixture-key", Endpoint: "ws" + strings.TrimPrefix(srv.URL, "http"),
		DrainIdleTimeout: 200 * time.Millisecond, DrainGraceTimeout: 3 * time.Second}.
		Run(ctx, core.SessionConfig{TargetLanguage: "zh"}, audio, events)
	if err != nil {
		t.Fatal(err)
	}
	close(events)
	var done []string
	for ev := range events {
		if ev.Type == "translation_done" {
			done = append(done, ev.Text)
		}
	}
	if len(done) != 2 || done[0] != "A" || !strings.HasSuffix(done[1], "B") {
		t.Fatalf("translation_done = %q", done)
	}
}
