package core

import (
	"context"
	"log"
	"sync/atomic"
	"time"

	"tomoru/internal/asr"
	"tomoru/internal/prefs"
	"tomoru/internal/translate"
	"tomoru/internal/usage"
)

type Today struct {
	Day string
	usage.Counts
	Translated int
}

func (c *Core) loadStats() {
	if c.deps.StatsPath == "" {
		return
	}
	l, err := usage.Load(c.deps.StatsPath)
	if err != nil {
		log.Println("stats:", err)
	}
	c.ledger = l
}

func (c *Core) RunFor() time.Duration {
	if !c.Running || c.runSince.IsZero() {
		return 0
	}
	return max(0, c.reports.endAt(c.now()).Sub(c.runSince))
}

func (c *Core) TodayStats() Today {
	now := c.now()
	day := usage.DayOf(now)
	l := c.usageAt(now)
	t := Today{Day: day, Counts: l.Day(day)}
	for _, d := range l.Days {
		if d.Date == day {
			t.Translated = d.TotalOf(func(u usage.Use) bool { return !u.Untranslated }).Lines
		}
	}
	return t
}

func (c *Core) Usage() usage.Ledger { return c.usageAt(c.now()) }

func (c *Core) usageAt(now time.Time) usage.Ledger {
	l := c.ledger.Clone()
	if c.Running {
		c.addRunUsage(&l, now)
	}
	return l
}

func (c *Core) addRunUsage(l *usage.Ledger, now time.Time) {
	if c.runSince.IsZero() {
		return
	}
	days, end := c.reports.usageSnapshot(now)
	for _, d := range days.Days {
		l.Add(d.Date, c.runEngines, d.Total())
	}
	l.AddRun(c.runSince, end, c.runEngines)
}

func engines(p prefs.Prefs) usage.Engines {
	e := mtEngines(p, p.MT)
	e.ASR = p.ASR
	if s, ok := asr.ByID(p.ASR); ok && s.Cloud {
		if a, ok := p.API(p.ASR); ok {
			e.ASRModel = a.Model
		}
		if e.ASRModel == "" && len(s.Models) > 0 {
			e.ASRModel = s.Models[0]
		}
	}
	if !p.Translates() {
		e = usage.Engines{ASR: e.ASR, ASRModel: e.ASRModel, Untranslated: true}
	}
	return e
}

func mtEngines(p prefs.Prefs, mt string) usage.Engines {
	e := usage.Engines{MT: mt}
	if id, ok := prefs.EndpointOf(mt); ok {
		if ep, ok := p.Endpoint(id); ok {
			e.MTName, e.MTModel = ep.Name, ep.Model
		}
	}
	if s, ok := MTServiceByID(mt); ok {
		a, _ := p.API(mt)
		if a == nil {
			a = &prefs.Service{}
		}
		e.MTModel = s.endpoint(*a).Model
	}
	return e
}

func (c *Core) endRun() {
	if c.runSince.IsZero() {
		return
	}
	defer func() { c.runSince = time.Time{} }()
	if !c.Prefs.Onboarded {
		return
	}
	c.addRunUsage(&c.ledger, c.now())
	c.saveStats()
}

type tokens struct{ in, out atomic.Int64 }

func (t *tokens) count(ctx context.Context) context.Context {
	return translate.WithUsage(ctx, func(u translate.Usage) { t.in.Add(int64(u.In)); t.out.Add(int64(u.Out)) })
}

func (t *tokens) used() translate.Usage {
	return translate.Usage{In: int(t.in.Load()), Out: int(t.out.Load())}
}

func (c *Core) imageTranslated(via string, used translate.Usage, took time.Duration) {
	n := usage.Counts{Images: 1, InTokens: used.In, OutTokens: used.Out}
	n.Latency.Picture.Add(took)
	c.translatedOnDemand(usage.ForPictures, via, n)
}

func (c *Core) selectionTranslated(via string, chars int, used translate.Usage, took time.Duration) {
	n := usage.Counts{Selections: 1, SelectedChars: chars, InTokens: used.In, OutTokens: used.Out}
	n.Latency.Selection.Add(took)
	c.translatedOnDemand(usage.ForSelections, via, n)
}

func (c *Core) translatedOnDemand(of, via string, n usage.Counts) {
	if !c.Prefs.Onboarded {
		return
	}
	e := mtEngines(c.Prefs, via)
	e.For = of
	c.ledger.Add(usage.DayOf(c.now()), e, n)
	c.saveStats()
}

func (c *Core) saveStats() {
	if path := c.deps.StatsPath; path != "" {
		if err := c.ledger.Save(path); err != nil {
			log.Println("stats:", err)
		}
	}
}

func (c *Core) now() time.Time {
	if c.deps.Now != nil {
		return c.deps.Now()
	}
	return time.Now()
}
