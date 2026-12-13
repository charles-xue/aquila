package openai

import (
	"context"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"

	"tomoru/internal/engine"
)

type fakeRealtime struct {
	t       *testing.T
	refuse  string
	mu      sync.Mutex
	config  map[string]any
	sent    int
	commits int
	script  func(n int, item string) []map[string]any
	conn    *websocket.Conn
}

func (f *fakeRealtime) serve(w http.ResponseWriter, r *http.Request) {
	if r.Header.Get("Authorization") == "Bearer bad" {
		http.Error(w, "no", http.StatusUnauthorized)
		return
	}
	if r.URL.Path != "/v1/realtime" || r.URL.Query().Get("intent") != "transcription" {
		f.t.Errorf("connected to %s", r.URL)
	}
	c, err := websocket.Accept(w, r, nil)
	if err != nil {
		return
	}
	c.SetReadLimit(1 << 22)
	f.mu.Lock()
	f.conn = c
	f.mu.Unlock()
	ctx := context.Background()
	send := func(ev map[string]any) {
		b, _ := json.Marshal(ev)
		c.Write(ctx, websocket.MessageText, b)
	}
	send(map[string]any{"type": "session.created"})
	for {
		_, b, err := c.Read(ctx)
		if err != nil {
			return
		}
		var ev map[string]any
		json.Unmarshal(b, &ev)
		switch ev["type"] {
		case "session.update":
			f.mu.Lock()
			f.config = ev
			f.mu.Unlock()
			if f.refuse != "" {
				send(map[string]any{"type": "error", "error": map[string]any{"type": "invalid_request_error", "message": f.refuse}})
			} else {
				send(map[string]any{"type": "session.updated"})
			}
		case "input_audio_buffer.append":
			pcm, _ := base64.StdEncoding.DecodeString(ev["audio"].(string))
			f.mu.Lock()
			f.sent += len(pcm)
			f.mu.Unlock()
		case "input_audio_buffer.commit":
			f.mu.Lock()
			n := f.commits
			f.commits++
			f.mu.Unlock()
			item := "item_" + string(rune('a'+n))
			send(map[string]any{"type": "input_audio_buffer.committed", "item_id": item})
			for _, e := range f.script(n, item) {
				send(e)
			}
		}
	}
}

func delta(item, text string) map[string]any {
	return map[string]any{"type": "conversation.item.input_audio_transcription.delta", "item_id": item, "delta": text}
}

func completed(item, text string) map[string]any {
	return map[string]any{"type": "conversation.item.input_audio_transcription.completed", "item_id": item, "transcript": text}
}

func feedRT(r *Realtime, spans [][2]float64, seconds float64) {
	chunk := base64.StdEncoding.EncodeToString(make([]byte, 2*engineRate/10))
	r.Voice(engine.Event{Type: "voice", On: false, T: 0})
	next := 0
	on := false
	for i := 0; i < int(seconds*10+.5); i++ {
		t := float64(i) / 10
		if next < len(spans) {
			s := spans[next]
			if !on && t >= s[0]+.064 {
				r.Voice(engine.Event{Type: "voice", On: true, T: s[0]})
				on = true
			}
			if on && t >= s[1]+.064 {
				r.Voice(engine.Event{Type: "voice", On: false, T: s[1]})
				on = false
				next++
			}
		}
		r.Audio(engine.Event{Type: "audio", PCM: chunk})
	}
}

func TestRealtimeSession(t *testing.T) {
	f := &fakeRealtime{t: t}
	f.script = func(n int, item string) []map[string]any {
		if n == 0 {
			return []map[string]any{delta(item, " Hello"), delta(item, " there")}
		}
		return []map[string]any{delta(item, " How are"), completed(item, "How are you?"), completed("item_a", "Hello there.")}
	}
	srv := httptest.NewServer(http.HandlerFunc(f.serve))
	defer srv.Close()

	var mu sync.Mutex
	var evs []engine.Event
	r := StartRealtime(RealtimeConfig{Config: Config{URL: srv.URL, Key: "k", Keywords: []string{"一心", "葦名"}}, About: "只狼的对话"}, "ja", func(ev engine.Event) {
		mu.Lock()
		evs = append(evs, ev)
		mu.Unlock()
	})
	feedRT(r, [][2]float64{{1, 2}, {3, 4}}, 6)
	deadline := time.Now().Add(5 * time.Second)
	for {
		mu.Lock()
		finals := 0
		for _, e := range evs {
			if e.Type == "result" && e.Final {
				finals++
			}
		}
		mu.Unlock()
		if finals == 2 || time.Now().After(deadline) {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	r.Stop()
	<-r.Done()
	if r.Err() != nil {
		t.Fatal(r.Err())
	}

	f.mu.Lock()
	input := f.config["session"].(map[string]any)["audio"].(map[string]any)["input"].(map[string]any)
	format, tr := input["format"].(map[string]any), input["transcription"].(map[string]any)
	if format["rate"] != float64(serviceRate) || tr["model"] != LiveModel || input["turn_detection"] != nil || tr["languages"].([]any)[0] != "ja" ||
		len(tr["keywords"].([]any)) != 2 || tr["prompt"] != "只狼的对话" {
		t.Errorf("configured %v", input)
	}
	if sec := float64(f.sent) / 2 / serviceRate; sec < 3 || sec > 4.5 || f.commits != 2 {
		t.Errorf("sent %.2f s in %d turns", sec, f.commits)
	}
	f.mu.Unlock()
	if s := r.Sent(); s < 3 || s > 4.5 {
		t.Errorf("Sent %.2f", s)
	}

	var finals []string
	sawVolatile := false
	for _, e := range evs {
		switch {
		case e.Type == "result" && e.Final:
			finals = append(finals, e.Text())
			if e.Start >= e.End || *e.Tokens[0].Start != e.Start {
				t.Errorf("timed %+v", e)
			}
		case e.Type == "result" && e.Text() == " Hello there":
			sawVolatile = true
		}
	}
	if strings.Join(finals, "|") != " Hello there.| How are you?" || !sawVolatile {
		t.Errorf("finals %q, volatile seen %v", finals, sawVolatile)
	}
}

func TestRealtimeRefused(t *testing.T) {
	f := &fakeRealtime{t: t, refuse: "Invalid 'session.audio.input.format.rate'"}
	srv := httptest.NewServer(http.HandlerFunc(f.serve))
	defer srv.Close()
	r := StartRealtime(RealtimeConfig{Config: Config{URL: srv.URL, Key: "bad"}}, "en", func(engine.Event) {})
	<-r.Done()
	if !errors.Is(r.Err(), ErrAuth) {
		t.Errorf("a refused key: %v", r.Err())
	}
	var e *Error
	if _, err := TestRealtime(context.Background(), Config{URL: srv.URL, Key: "k"}); !errors.As(err, &e) || !strings.Contains(e.Message, "rate") {
		t.Errorf("a refused configuration: %v", err)
	}
}

func TestStreams(t *testing.T) {
	f := &fakeRealtime{t: t}
	live := httptest.NewServer(http.HandlerFunc(f.serve))
	defer live.Close()
	refusing := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c, err := websocket.Accept(w, r, nil)
		if err != nil {
			return
		}
		c.Write(r.Context(), websocket.MessageText, []byte(`{"type":"error","error":{"type":"invalid_request_error","message":"The current model does not support realtime transcription."}}`))
		c.Close(websocket.StatusNormalClosure, "")
	}))
	defer refusing.Close()
	otherProtocol := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c, err := websocket.Accept(w, r, nil)
		if err != nil {
			return
		}
		c.Write(r.Context(), websocket.MessageText, []byte(`{"type":"error","error":"Missing required field: model","code":"invalid_event"}`))
		c.Read(r.Context())
	}))
	defer otherProtocol.Close()
	silent := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c, err := websocket.Accept(w, r, nil)
		if err != nil {
			return
		}
		c.Write(r.Context(), websocket.MessageText, []byte(`{"type":"session.created"}`))
		c.Read(r.Context())
	}))
	defer silent.Close()
	defer func(w time.Duration) { opening = w }(opening)
	opening = 200 * time.Millisecond
	httpOnly := httptest.NewServer(http.NotFoundHandler())
	defer httpOnly.Close()
	busy := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "busy", http.StatusServiceUnavailable)
	}))
	defer busy.Close()
	for _, c := range []struct {
		name    string
		cfg     Config
		streams bool
		err     bool
	}{
		{"live transcription", Config{URL: live.URL, Model: "voxtral"}, true, false},
		{"no model at another address", Config{URL: live.URL}, true, false},
		{"a model without it", Config{URL: refusing.URL, Model: "qwen3-asr"}, false, false},
		{"another realtime protocol", Config{URL: otherProtocol.URL, Model: "qwen3-asr"}, false, false},
		{"a session that never answers", Config{URL: silent.URL, Model: "qwen3-asr"}, false, false},
		{"no WebSocket", Config{URL: httpOnly.URL, Model: "whisper"}, false, false},
		{"a refused key", Config{URL: live.URL, Key: "bad", Model: "voxtral"}, false, true},
		{"a busy service", Config{URL: busy.URL, Model: "voxtral"}, false, true},
		{"OpenAI's live model", Config{URL: busy.URL, Model: LiveModel}, true, false},
		{"OpenAI's transcription model", Config{URL: busy.URL, Model: Models[0]}, false, false},
		{"OpenAI's default", Config{}, true, false},
	} {
		streams, err := Streams(context.Background(), c.cfg)
		if streams != c.streams || (err != nil) != c.err {
			t.Errorf("%s: streams %v, %v", c.name, streams, err)
		}
	}
}

func TestUpsample(t *testing.T) {
	in := make([]byte, 0, 200)
	for i := range 100 {
		in = binary.LittleEndian.AppendUint16(in, uint16(int16(i*30)))
	}
	var whole, parts upsampler
	a := whole.convert(in)
	b := append(parts.convert(in[:62]), parts.convert(in[62:])...)
	if len(a) != len(b) || string(a) != string(b) || len(a)/2 < 148 || len(a)/2 > 150 {
		t.Fatalf("%d and %d samples", len(a)/2, len(b)/2)
	}
	for i := 1; i < len(a)/2; i++ {
		d := int16(binary.LittleEndian.Uint16(a[2*i:])) - int16(binary.LittleEndian.Uint16(a[2*i-2:]))
		if d != 20 {
			t.Fatalf("sample %d steps %d", i, d)
		}
	}
}

func TestRealtimeOrder(t *testing.T) {
	f := &fakeRealtime{t: t}
	f.script = func(n int, item string) []map[string]any {
		if n == 0 {
			return nil
		}
		return []map[string]any{delta(item, " そなたからも何かあるのか？"), completed("item_a", "狼よ、"), completed(item, "そなたからも何かあるのか？")}
	}
	srv := httptest.NewServer(http.HandlerFunc(f.serve))
	defer srv.Close()
	var mu sync.Mutex
	var evs []engine.Event
	r := StartRealtime(RealtimeConfig{Config: Config{URL: srv.URL, Key: "k"}}, "ja", func(ev engine.Event) {
		mu.Lock()
		evs = append(evs, ev)
		mu.Unlock()
	})
	feedRT(r, [][2]float64{{1, 1.6}, {2.4, 4}}, 6)
	r.Stop()
	<-r.Done()
	var order []string
	for _, e := range evs {
		if e.Type == "result" && e.Text() != "" {
			order = append(order, fmt.Sprint(e.Final, ":", strings.TrimSpace(e.Text())))
		}
	}
	if len(order) == 0 || order[0] != "true:狼よ、" {
		t.Errorf("results %q", order)
	}
}
