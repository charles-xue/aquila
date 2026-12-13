package core

import (
	"context"
	"log"
	"path/filepath"
	"sync"
	"time"

	"tomoru/internal/asr"
	"tomoru/internal/asr/batch"
	"tomoru/internal/lang"
	"tomoru/internal/live"
	"tomoru/internal/models"
)

func (c *Core) Toggle() {
	if c.Running {
		c.Stop()
	} else {
		c.Start()
	}
}

func (c *Core) Start() {
	if c.closed || c.work.ctx.Err() != nil {
		return
	}
	c.stop()
	c.EngineService.forgetKeys()
	c.fitLangs()
	p := c.effective()
	c.runSince, c.runEngines = c.now(), engines(p)
	c.speakers = p.Speakers && c.speakerModel()
	bin, err := c.deps.EnginePath()
	if err != nil {
		c.SessionController.start(sessionRequest{Err: err})
		return
	}
	var turnOnce sync.Once
	var shared batch.Turns
	turns := func() batch.Turns {
		turnOnce.Do(func() { shared = c.speakerTurns(p) })
		return shared
	}
	recognize, err := c.localRecognizer(p.ASR, turns)
	switch {
	case p.ASR == "":
		err = ErrNoASR
	case !hasKey(p.ASR, p.ASRAPIs):
		err = ErrASRCloudKey
	}
	if err != nil {
		c.SessionController.start(sessionRequest{Err: err})
		return
	}
	ready, local := c.EngineService.noTranslator(c.onDemandServer()), false
	if p.Translates() {
		ready, local, err = c.translator(p.MT)
		if local && err == nil {
			c.yieldServer(p.MT)
		}
	}
	c.syncHistoryPolicy()
	record := c.HistoryService.begin()
	cfg := live.Config{Now: c.now, Engine: bin, Recognize: recognize, Src: p.Src, Tgt: p.Tgt, App: p.Source, Draft: p.Draft && p.Translates(), Terms: c.applyTerms}
	if spec, ok := asr.ByID(p.ASR); ok {
		cfg.CommitVolatileSentences, cfg.FinalsEndUtterances = spec.CommitVolatileSentences, spec.FinalsEndUtterances
		if spec.Finalizer != nil {
			cfg.Finalizer = spec.Finalizer(p.Src)
		}
	}
	if m, local := models.ByID(p.MT); !local || !m.NoAbout {
		cfg.About = c.sceneAbout
	}
	cfg.LineMetadata = func() any { return c.HistoryService.policy.Load() }
	cfg.OnLine = func(ev live.LineEvent) {
		policy, ok := ev.Metadata.(*historyPolicy)
		if !ok {
			policy = c.HistoryService.policy.Load()
		}
		record.accept(ev, policy)
		c.work.Post(func() {
			if c.HistoryService.recording == record {
				c.HistoryService.drain()
			}
		})
	}
	request := sessionRequest{Config: cfg, Ready: ready, Local: local, Err: err}
	spec, _ := asr.ByID(p.ASR)
	served := spec.Model != nil && spec.Model.Served()
	if !served && c.deps.ASRServer != nil {
		c.deps.ASRServer.Stop()
	}
	switch {
	case spec.Cloud:
		providers, api, hints := c.EngineService, c.API(p.ASR), c.hints()
		request.Prepare = func(ctx context.Context, cfg *live.Config) error {
			cloud := providers.cloudConfig(api, "")
			if err := ctx.Err(); err != nil {
				return err
			}
			streams, err := asr.Streams(ctx, p.ASR, cloud)
			if err != nil {
				return err
			}
			if streams {
				cfg.Speakers = func() live.Speakers {
					t, _ := turns().(live.Speakers)
					return t
				}
			}
			cfg.Recognize, err = spec.New(asr.Env{Context: ctx, Service: cloud, Streams: streams, Scene: hints, Turns: turns})
			return err
		}
	case served:
		env := asr.Env{Server: c.deps.ASRServer, ModelPath: c.deps.Models.Path(p.ASR), Scene: c.hints(), Turns: turns}
		request.Prepare = func(ctx context.Context, cfg *live.Config) error {
			env.Context = ctx
			var err error
			if cfg.Recognize, err = spec.New(env); err != nil {
				return LocalASRError{err}
			}
			return nil
		}
	}
	c.SessionController.start(request)
}

func (c *Core) localRecognizer(id string, turns func() batch.Turns) (asr.Factory, error) {
	s, ok := asr.ByID(id)
	if !ok || s.Cloud || s.InEngine {
		return nil, nil
	}
	var env asr.Env
	env.Turns = turns
	if s.Model != nil {
		if c.deps.Models != nil && c.deps.Models.Moving().Active {
			return nil, ErrModelsMoving
		}
		if c.deps.Models == nil || c.deps.Models.Status(id).State != models.Ready {
			return nil, ErrASRMissing
		}
		if s.Model.Served() {
			if c.deps.ASRServer == nil {
				return nil, ErrASRMissing
			}
			return nil, nil
		}
		bin, err := c.deps.ASRPath()
		if err != nil {
			return nil, err
		}
		env.ASR, env.ModelDir = bin, filepath.Dir(c.deps.Models.Path(id))
	}
	return s.New(env)
}

func (c *Core) MoveModels(dir string) {
	if c.closed || c.deps.Models == nil || c.deps.Models.Moving().Active {
		return
	}
	dir = models.Destination(dir, c.deps.Models.Dir())
	running := c.Running
	c.stop()
	for _, s := range []Server{c.deps.Server, c.deps.ASRServer} {
		if s != nil {
			s.Stop()
		}
	}
	c.deps.Models.Move(dir, func(err error) {
		c.work.Post(func() {
			if err == nil {
				c.Prefs.ModelsDir = c.deps.Models.Dir()
				c.settingsChanged()
			} else {
				log.Println("models: moving:", err)
				c.changed()
			}
			if running {
				c.Start()
			}
		})
	})
	c.changed()
}

func (c *Core) Shutdown() {
	if c.closed {
		return
	}
	c.closed = true
	c.work.cancel()
	c.stop()
	c.HistoryService.drain()
	c.closeHistory()
	c.StopSpeaking()
	c.CloseImage()
	c.CancelLearning()
	c.CancelRetranslating()
	c.EngineService.stopTests()
	if m, ok := c.deps.Models.(interface{ Close() }); ok {
		m.Close()
	}
	for _, s := range []Server{c.deps.Server, c.deps.ASRServer} {
		if s != nil {
			s.Stop()
		}
	}
	if !c.work.close(3 * time.Second) {
		log.Println("shutdown: some workers did not stop within 3 seconds")
	}
	c.SavePrefs()
}

func (c *Core) Stop() {
	if c.stop() {
		c.freeModels()
		c.changed()
	}
}

func (c *Core) stop() bool { return c.SessionController.stop() }

func (c *Core) freeModels() {
	c.EngineService.freeServer(c.onDemandServer())
	if c.deps.ASRServer != nil {
		c.deps.ASRServer.Stop()
	}
}

func (c *Core) RestartIfRunning() {
	if c.Running {
		c.Start()
	}
}

func (c *Core) SetSrc(l string) { c.setLang(&c.Prefs.Src, &c.Prefs.Tgt, l) }

func (c *Core) SetTgt(l string) { c.setLang(&c.Prefs.Tgt, &c.Prefs.Src, l) }

func (c *Core) setLang(side, other *string, l string) {
	if l == *side {
		return
	}
	lang.Choose(side, other, l)
	c.fitLangs()
	c.keepLangs()
	c.RestartIfRunning()
	c.settingsChanged()
}

func (c *Core) Swap() {
	if !c.CanSwap() {
		return
	}
	c.Prefs.Src, c.Prefs.Tgt = c.Prefs.Tgt, c.Prefs.Src
	c.keepLangs()
	c.RestartIfRunning()
	c.settingsChanged()
}

func (c *Core) SetSource(id, name string) {
	if id == c.Prefs.Source {
		return
	}
	c.Prefs.Source, c.Prefs.SourceName = id, name
	c.RestartIfRunning()
	c.settingsChanged()
}
