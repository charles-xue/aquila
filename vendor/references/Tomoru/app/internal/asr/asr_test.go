package asr

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"

	"tomoru/internal/asr/openai"
	"tomoru/internal/models"
)

func TestSpecsOrder(t *testing.T) {
	var ids []string
	for _, s := range specs("darwin") {
		ids = append(ids, s.ID)
	}
	if len(ids) < 4 || ids[0] != "apple" || ids[len(ids)-2] != QwenCloud || ids[len(ids)-1] != OpenAI {
		t.Fatalf("the system's first, the cloud's last: %v", ids)
	}
	for _, s := range specs("windows") {
		if s.ID == "apple" {
			t.Fatal("Apple's recognition listed off macOS")
		}
	}
	for _, m := range models.All {
		if s, ok := ByID(m.ID); ok != m.ASR || ok && (s.Model == nil || s.Model.ID != m.ID) {
			t.Fatalf("model %s: listed %v as %+v", m.ID, ok, s)
		}
	}
}

type fakeServer struct{}

func (fakeServer) EnsureProjector(context.Context, string) (string, error) {
	return "http://127.0.0.1:1", nil
}

func TestSpecsMake(t *testing.T) {
	apple := specs("darwin")[0]
	if !apple.InEngine || apple.New != nil || !apple.SystemLangs {
		t.Fatal("the system's recognition must stay in the engine, in the system's languages")
	}
	var model, served Spec
	for _, s := range specs("windows") {
		switch {
		case s.Model == nil:
		case s.Model.Served():
			served = s
		default:
			model = s
		}
	}
	if _, err := served.New(Env{ASR: "/bin/asr", ModelDir: "/models/asr"}); !errors.Is(err, ErrLocal) {
		t.Fatalf("a served model without its server: %v", err)
	}
	if f, err := served.New(Env{Server: fakeServer{}, ModelPath: "/models/q.gguf"}); f == nil || err != nil {
		t.Fatalf("a served model: %v", err)
	}
	if !served.CommitVolatileSentences || served.FinalsEndUtterances {
		t.Error("an untimed model's volatile sentence ends commit; its finals end stretches")
	}
	if _, err := model.New(Env{}); !errors.Is(err, ErrLocal) {
		t.Fatalf("a local model without its paths: %v", err)
	}
	if f, err := model.New(Env{ASR: "/bin/asr", ModelDir: "/models/asr"}); f == nil || err != nil {
		t.Fatalf("a local model with its paths: %v", err)
	}
	if !apple.FinalsEndUtterances || !apple.CommitVolatileSentences || apple.Finalizer == nil || model.FinalsEndUtterances || model.CommitVolatileSentences {
		t.Error("only services end utterances with final results, and only theirs hold volatile sentence ends")
	}
	if apple.Auto || !model.Auto || !served.Auto {
		t.Error("the models tell the language they hear; Apple's recognition is told it")
	}
	cloud, ok := ByID(QwenCloud)
	if !ok || !cloud.Cloud || !cloud.Billed || !cloud.Key || cloud.Langs == nil || !cloud.FinalsEndUtterances || !cloud.CommitVolatileSentences {
		t.Fatalf("the cloud's entry: %+v", cloud)
	}
	if f, err := cloud.New(Env{Service: Service{Key: "k"}}); f == nil || err != nil {
		t.Fatalf("the cloud's factory: %v", err)
	}
	oa, ok := ByID(OpenAI)
	if !ok || !oa.Cloud || !oa.Billed || !oa.Key || oa.FinalsEndUtterances || oa.URL == "" || len(oa.Models) < 2 || oa.Models[0] != "gpt-live-transcribe" {
		t.Fatalf("OpenAI's entry: %+v", oa)
	}
	var warmed []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		warmed = append(warmed, r.URL.Path)
		if r.Header.Get("Authorization") == "Bearer bad" {
			http.Error(w, "no", http.StatusUnauthorized)
			return
		}
		w.Write([]byte(`{"text":""}`))
	}))
	defer srv.Close()
	for _, c := range []struct {
		env    Env
		warms  bool
		refuse bool
	}{
		{Env{Service: Service{Key: "k"}, Streams: true}, false, false},
		{Env{Service: Service{URL: srv.URL, Model: "gpt-transcribe", Key: "k"}}, true, false},
		{Env{Service: Service{URL: srv.URL, Model: "qwen3-asr", Key: "bad"}}, true, true},
	} {
		warmed = nil
		f, err := oa.New(c.env)
		if (len(warmed) == 1) != c.warms || c.warms && warmed[0] != "/v1/audio/transcriptions" {
			t.Errorf("%+v: requests %q", c.env, warmed)
		}
		if c.refuse != errors.Is(err, openai.ErrAuth) || !c.refuse && (f == nil || err != nil) {
			t.Errorf("%+v: OpenAI's factory: %v", c.env, err)
		}
	}
	if _, ok := ByID("unknown"); ok {
		t.Fatal("an unknown recognizer found")
	}
}

func TestStreams(t *testing.T) {
	for _, c := range []struct {
		id, model string
		streams   bool
	}{
		{QwenCloud, "", true},
		{OpenAI, openai.RealtimeModels[0], true},
		{OpenAI, openai.Models[0], false},
		{"sensevoice-small", "", false},
		{"apple", "", false},
	} {
		if got, err := Streams(context.Background(), c.id, Service{Model: c.model}); err != nil || got != c.streams {
			t.Errorf("%s %s streams %v, want %v", c.id, c.model, got, c.streams)
		}
	}
}

func TestHints(t *testing.T) {
	s := Scene{Names: []string{"一心", "葦名", "竜胤"}, About: " 只狼的对话 "}
	for _, c := range []struct {
		max  int
		want string
	}{{100, "只狼的对话\n一心、葦名、竜胤"}, {12, "只狼的对话\n一心、葦名"}, {3, "只狼的"}} {
		if got := s.Hints("、", c.max); got != c.want {
			t.Errorf("Hints(%d) = %q, want %q", c.max, got, c.want)
		}
	}
	if got := (Scene{Names: []string{"a", "b"}}).Hints(", ", 100); got != "a, b" {
		t.Errorf("no description: %q", got)
	}
}
