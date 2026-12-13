package asr

import (
	"context"
	"errors"
	"log"
	"runtime"
	"slices"
	"strings"
	"sync"
	"time"

	"tomoru/internal/asr/apple"
	"tomoru/internal/asr/batch"
	"tomoru/internal/asr/llama"
	"tomoru/internal/asr/openai"
	"tomoru/internal/asr/qwencloud"
	"tomoru/internal/asr/sensevoice"
	"tomoru/internal/engine"
	"tomoru/internal/lang"
	"tomoru/internal/models"
)

type Recognizer interface {
	Audio(engine.Event) error
	Stop()
	Done() <-chan struct{}
	Err() error
}

type VoiceHearer interface {
	Voice(engine.Event)
}

type Factory func(lang string, on func(engine.Event)) (Recognizer, error)

const (
	QwenCloud = "qwen-cloud"
	OpenAI    = "openai"
)

type Spec struct {
	ID                      string
	Cloud                   bool
	Billed                  bool
	URL                     string
	Models                  []string
	Langs                   []string
	SystemLangs             bool
	Auto                    bool
	Model                   *models.Model
	Key                     bool
	SelfHosted              bool
	TakesScene              bool
	InEngine                bool
	CommitVolatileSentences bool
	FinalsEndUtterances     bool
	Finalizer               func(lang string) func(engine.Event) (through float64, ok bool)
	New                     func(env Env) (Factory, error)
	Test                    func(ctx context.Context, svc Service) (Tested, error)
}

func (s Spec) NeedsKey(url string) bool {
	base := strings.TrimSuffix(strings.TrimRight(strings.TrimSpace(url), "/"), "/v1")
	return s.Key && (!s.SelfHosted || base == "" || base == s.URL)
}

type Tested struct {
	Took      time.Duration
	Redecodes bool
}

type Env struct {
	Context             context.Context
	ASR                 string
	ModelDir, ModelPath string
	Server              Server
	Service             Service
	Streams             bool
	Scene               Scene
	Turns               func() batch.Turns
}

func (e Env) batch(dec batch.Decoder, caps batch.Caps, on func(engine.Event)) Recognizer {
	r := batch.Start(dec, caps, on)
	if e.Turns != nil {
		r.Turns(e.Turns())
	}
	return r
}

type Scene struct {
	Names []string
	About string
}

func (s Scene) Hints(sep string, max int) string {
	text := strings.TrimSpace(s.About)
	if len([]rune(text)) > max {
		text = string([]rune(text)[:max])
	}
	for i, n := range s.Names {
		add := n
		if i == 0 && text != "" {
			add = "\n" + n
		} else if i > 0 {
			add = sep + n
		}
		if len([]rune(text))+len([]rune(add)) > max {
			break
		}
		text += add
	}
	return text
}

type Server interface {
	EnsureProjector(ctx context.Context, path string) (url string, err error)
}

type Service struct {
	URL, Model, Key string
}

var ErrLocal = errors.New("asr: a local model needs what runs it")

func Specs() []Spec { return slices.Clone(specsOnce()) }

func ByID(id string) (Spec, bool) {
	for _, s := range specsOnce() {
		if s.ID == id {
			return s, true
		}
	}
	return Spec{}, false
}

var specsOnce = sync.OnceValue(func() []Spec { return specs(runtime.GOOS) })

func Streams(ctx context.Context, id string, svc Service) (bool, error) {
	switch id {
	case QwenCloud:
		return true, nil
	case OpenAI:
		return openai.Streams(ctx, openAI(svc))
	}
	return false, nil
}

func specs(goos string) []Spec {
	var ss []Spec
	if goos == "darwin" {
		ss = append(ss, Spec{ID: "apple", InEngine: true, SystemLangs: true, CommitVolatileSentences: true, FinalsEndUtterances: true, Finalizer: apple.Finalizer})
	}
	for i := range models.All {
		m := &models.All[i]
		switch {
		case !m.ASR:
		case m.Served():
			ss = append(ss, Spec{ID: m.ID, Langs: m.Langs, Auto: true, Model: m, CommitVolatileSentences: true, TakesScene: true, New: served})
		default:
			ss = append(ss, Spec{ID: m.ID, Langs: m.Langs, Auto: true, Model: m, New: local})
		}
	}
	ss = append(ss, Spec{ID: QwenCloud, Cloud: true, Billed: true, Langs: qwencloud.Langs, Key: true, TakesScene: true, CommitVolatileSentences: true, FinalsEndUtterances: true,
		URL: qwencloud.DefaultHost, Models: qwencloud.Models,
		New: func(env Env) (Factory, error) {
			cfg := qwen(env.Service)
			cfg.Vocabulary, cfg.Context = env.Scene.Names, env.Scene.Hints("、", qwencloud.ContextLimit)
			return func(lang string, on func(engine.Event)) (Recognizer, error) {
				return qwencloud.Start(cfg, lang, on), nil
			}, nil
		},
		Test: func(ctx context.Context, svc Service) (Tested, error) {
			took, err := qwencloud.Test(ctx, qwen(svc))
			return Tested{Took: took}, err
		}})
	ss = append(ss, Spec{ID: OpenAI, Cloud: true, Billed: true, Langs: lang.Spoken(), Key: true, SelfHosted: true, TakesScene: true, CommitVolatileSentences: true,
		URL: openai.DefaultURL, Models: append(slices.Clone(openai.RealtimeModels[:1]), openai.Models...),
		New: func(env Env) (Factory, error) {
			cfg := openAI(env.Service)
			cfg.Keywords = env.Scene.Names
			if !env.Streams {
				if err := warmOpenAI(env.Context, cfg); err != nil {
					return nil, err
				}
			}
			return func(lang string, on func(engine.Event)) (Recognizer, error) {
				if env.Streams {
					return openai.StartRealtime(openai.RealtimeConfig{Config: cfg, About: env.Scene.About}, lang, on), nil
				}
				return env.batch(openai.New(cfg, lang), openai.Caps, on), nil
			}, nil
		},
		Test: func(ctx context.Context, svc Service) (Tested, error) {
			cfg := openAI(svc)
			start := time.Now()
			streams, err := openai.Streams(ctx, cfg)
			switch {
			case err != nil:
				return Tested{Took: time.Since(start)}, err
			case streams:
				took, err := openai.TestRealtime(ctx, cfg)
				return Tested{Took: took}, err
			}
			took, err := openai.Test(ctx, cfg)
			return Tested{Took: took, Redecodes: true}, err
		}})
	for i := range ss {
		if ss[i].Cloud {
			ss[i].New = watched(ss[i].New)
		}
	}
	return ss
}

const warming = 2 * time.Minute

func warmOpenAI(ctx context.Context, cfg openai.Config) error {
	if ctx == nil {
		ctx = context.Background()
	}
	ctx, cancel := context.WithTimeout(ctx, warming)
	defer cancel()
	err := openai.Warm(ctx, cfg)
	if errors.Is(err, openai.ErrAuth) {
		return err
	}
	if err != nil {
		log.Printf("asr: warming the transcription API: %v", err)
	}
	return nil
}

func qwen(svc Service) qwencloud.Config {
	return qwencloud.Config{Host: svc.URL, Model: svc.Model, Key: svc.Key}
}

func openAI(svc Service) openai.Config {
	return openai.Config{URL: svc.URL, Model: svc.Model, Key: svc.Key}
}

func served(env Env) (Factory, error) {
	if env.Server == nil || env.ModelPath == "" {
		return nil, ErrLocal
	}
	ctx := env.Context
	if ctx == nil {
		ctx = context.Background()
	}
	url, err := env.Server.EnsureProjector(ctx, env.ModelPath)
	if err != nil {
		return nil, err
	}
	hints := Scene{Names: env.Scene.Names}.Hints(", ", llama.ContextLimit)
	return func(lang string, on func(engine.Event)) (Recognizer, error) {
		return env.batch(llama.New(url, lang, hints), llama.Caps, on), nil
	}, nil
}

func local(env Env) (Factory, error) {
	if env.ASR == "" || env.ModelDir == "" {
		return nil, ErrLocal
	}
	return func(lang string, on func(engine.Event)) (Recognizer, error) {
		d, err := sensevoice.Start(env.ASR, env.ModelDir, lang)
		if err != nil {
			return nil, err
		}
		return env.batch(d, sensevoice.Caps, on), nil
	}, nil
}
