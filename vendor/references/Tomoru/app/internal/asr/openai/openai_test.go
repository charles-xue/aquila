package openai

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func TestDecode(t *testing.T) {
	var got []map[string]string
	var auth, path string
	var audio []byte
	answers := []string{`{"text":"その後、大事はないか。"}`, `{"text":"その後、大事"}`, `{"text":" Hello."}`}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		auth, path = r.Header.Get("Authorization"), r.URL.Path
		if err := r.ParseMultipartForm(1 << 20); err != nil {
			t.Error(err)
		}
		fields := map[string]string{}
		for k, v := range r.MultipartForm.Value {
			fields[k] = v[0]
		}
		got = append(got, fields)
		f, h, err := r.FormFile("file")
		if err != nil || !strings.HasSuffix(h.Filename, ".wav") {
			t.Errorf("file %v %v", h, err)
		} else {
			audio, _ = io.ReadAll(f)
		}
		w.Write([]byte(answers[len(got)-1]))
	}))
	defer srv.Close()
	d := New(Config{URL: srv.URL + "/v1/", Key: "sk-1"}, "zh-Hant")
	defer d.Stop()
	d.recent = true
	if _, err := New(Config{URL: srv.URL}, "en").Decode(context.Background(), nil); err != nil || auth != "" {
		t.Fatalf("no key sent %q: %v", auth, err)
	}
	got = got[:0]
	ps, err := d.Decode(context.Background(), make([]byte, 3200))
	if err != nil || len(ps) != 11 || ps[0].Text != "そ" || ps[10].Text != "。" {
		t.Fatalf("%v %v", ps, err)
	}
	if path != "/v1/audio/transcriptions" || auth != "Bearer sk-1" || len(audio) != 44+3200 || string(audio[:4]) != "RIFF" {
		t.Fatalf("path %q, auth %q, %d bytes", path, auth, len(audio))
	}
	f := got[0]
	if f["model"] != Models[0] || f["language"] != "zh" || f["response_format"] != "json" || f["prompt"] != "" {
		t.Fatalf("fields %v", f)
	}
	if _, err := d.Decode(context.Background(), make([]byte, 3200)); err != nil {
		t.Fatal(err)
	}
	if got[1]["prompt"] != "" {
		t.Errorf("a decode before any final text had the prompt %q", got[1]["prompt"])
	}
	d.Heard(ps)
	if _, err := d.Decode(context.Background(), make([]byte, 3200)); err != nil {
		t.Fatal(err)
	}
	if got[2]["prompt"] != "その後、大事はないか。" {
		t.Errorf("the decode after a final text had the prompt %q", got[2]["prompt"])
	}
	if d := New(Config{URL: srv.URL}, "en"); d.recent || !New(Config{URL: DefaultURL + "/v1"}, "en").recent {
		t.Error("what was said goes to a server other than OpenAI's")
	}
}

func TestISO639(t *testing.T) {
	for in, want := range map[string]string{"ja": "ja", "zh": "zh", "zh-Hant": "zh", "yue": "", "fil": "", "pt": "pt"} {
		if got := iso639(in); got != want {
			t.Errorf("iso639(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestTail(t *testing.T) {
	if got := tail("短い。", 10); got != "短い。" {
		t.Error(got)
	}
	if got := tail("one two three four five six", 12); got != "five six" {
		t.Errorf("%q", got)
	}
}

func TestErrors(t *testing.T) {
	var calls atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.Header.Get("Authorization") {
		case "Bearer bad":
			http.Error(w, `{"error":{"message":"Incorrect API key provided"}}`, http.StatusUnauthorized)
		case "Bearer model":
			http.Error(w, `{"error":{"message":"The model does not exist"}}`, http.StatusBadRequest)
		default:
			if calls.Add(1) == 1 {
				http.Error(w, "busy", http.StatusBadGateway)
				return
			}
			w.Write([]byte(`{"text":"ok"}`))
		}
	}))
	defer srv.Close()
	if _, err := New(Config{URL: srv.URL, Key: "bad"}, "en").Decode(context.Background(), nil); !errors.Is(err, ErrAuth) {
		t.Errorf("a refused key: %v", err)
	}
	var e *Error
	if _, err := New(Config{URL: srv.URL, Key: "model"}, "en").Decode(context.Background(), nil); !errors.As(err, &e) || e.Message != "The model does not exist" {
		t.Errorf("a bad model: %v", err)
	}
	if ps, err := New(Config{URL: srv.URL, Key: "ok"}, "en").Decode(context.Background(), nil); err != nil || len(ps) != 1 || calls.Load() != 2 {
		t.Errorf("tried again: %v %v, %d calls", ps, err, calls.Load())
	}
	if took, err := Test(context.Background(), Config{URL: srv.URL, Key: "ok"}); err != nil || took < 0 {
		t.Errorf("test: %v %v", took, err)
	}
}

func TestHung(t *testing.T) {
	var calls atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		io.Copy(io.Discard, r.Body)
		if calls.Add(1) == 1 {
			<-r.Context().Done()
			return
		}
		w.Write([]byte(`{"text":"ok"}`))
	}))
	defer srv.Close()
	d := New(Config{URL: srv.URL}, "en")
	d.client.Timeout = 100 * time.Millisecond
	if ps, err := d.Decode(context.Background(), nil); err != nil || len(ps) != 1 || calls.Load() != 2 {
		t.Errorf("after a hung request: %v %v, %d calls", ps, err, calls.Load())
	}
}

func TestStop(t *testing.T) {
	release := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		select {
		case <-release:
		case <-r.Context().Done():
		}
	}))
	defer srv.Close()
	defer close(release)
	d := New(Config{URL: srv.URL}, "en")
	errc := make(chan error, 1)
	go func() { _, err := d.Decode(context.Background(), nil); errc <- err }()
	time.Sleep(50 * time.Millisecond)
	d.Stop()
	select {
	case err := <-errc:
		if err == nil {
			t.Fatal("a stopped decode succeeded")
		}
	case <-time.After(5 * time.Second):
		t.Fatal("Stop did not cancel the decode")
	}
}

func TestKeywords(t *testing.T) {
	var got []map[string][]string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		r.ParseMultipartForm(1 << 20)
		got = append(got, r.MultipartForm.Value)
		w.Write([]byte(`{"text":"一心様より。"}`))
	}))
	defer srv.Close()
	names := []string{"一心", "葦<名>", "竜\n胤"}
	official := New(Config{Model: "gpt-transcribe", Keywords: names}, "ja")
	official.client.Transport = to(srv.URL)
	official.Decode(context.Background(), nil)
	d := New(Config{URL: srv.URL, Model: "whisper-large-v3", Keywords: names}, "ja")
	ps, _ := d.Decode(context.Background(), nil)
	d.Heard(ps)
	d.Decode(context.Background(), nil)
	if k := got[0]["keywords[]"]; strings.Join(k, "|") != "一心|葦名|竜 胤" || got[0]["prompt"] != nil {
		t.Errorf("gpt-transcribe: %v", got[0])
	}
	if p := got[1]["prompt"]; len(p) != 1 || p[0] != "一心, 葦名, 竜 胤." || got[1]["keywords[]"] != nil {
		t.Errorf("another model: %v", got[1])
	}
	if p := got[2]["prompt"]; len(p) != 1 || p[0] != "一心, 葦名, 竜 胤." {
		t.Errorf("then: %v", got[2]["prompt"])
	}
	New(Config{URL: srv.URL, Keywords: names}, "ja").Decode(context.Background(), nil)
	if p := got[3]["prompt"]; len(p) != 1 || p[0] != "一心, 葦名, 竜 胤." || got[3]["keywords[]"] != nil {
		t.Errorf("gpt-transcribe at another address: %v", got[3])
	}
}

type to string

func (u to) RoundTrip(r *http.Request) (*http.Response, error) {
	t, _ := url.Parse(string(u))
	r = r.Clone(r.Context())
	r.URL.Scheme, r.URL.Host = t.Scheme, t.Host
	return http.DefaultTransport.RoundTrip(r)
}
