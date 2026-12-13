package guide

import (
	"cmp"
	"slices"
	"time"

	"github.com/egoist/mygo/ui"

	"tomoru/internal/core"
	"tomoru/internal/models"
	"tomoru/internal/prefs"
	"tomoru/internal/ui/assets"
	"tomoru/internal/ui/kit"
	"tomoru/internal/ui/shared"
	"tomoru/internal/ui/subtitle"
	"tomoru/locales"
)

func (g *Guide) recognition(c *ui.Context) {
	g.part(c, 0, func() {
		title(c, locales.EnginesAsr())
		body(c, locales.GuideEnginesLater())
	})
	g.part(c, 1, func() { g.recognitionChoices(c) })
}

func (g *Guide) recognitionChoices(c *ui.Context) {
	k := g.core
	ui.Column(c).Gap(kit.Space(3)).Children(func() {
		g.recognitionOptions(c, k)
		g.modelsFolder(c)
	})
}

func (g *Guide) recognitionOptions(c *ui.Context, k *core.Core) {
	ui.Column(c).Gap(kit.Space(2)).Role(ui.RoleRadioGroup).Label(locales.GuideAsrChoose()).Children(func() {
		section(c, locales.TagLocal())
		var rows []kit.Option
		var takes []func()
		if prefs.SystemASR() != "" {
			o, take := g.systemOption(c)
			rows, takes = append(rows, o), append(takes, take)
		}
		for _, f := range k.Families(core.ASR) {
			if f[0].Model != nil {
				o, take := g.modelOption(c, f)
				rows, takes = append(rows, o), append(takes, take)
			}
		}
		choices(c, rows, takes)
	})
}

func (g *Guide) translation(c *ui.Context) {
	g.part(c, 0, func() {
		title(c, locales.EnginesMt())
		body(c, locales.GuideMtLater())
	})
	g.part(c, 1, func() { g.translationChoices(c) })
}

func (g *Guide) translationChoices(c *ui.Context) {
	k := g.core
	ui.Column(c).Gap(kit.Space(2)).Role(ui.RoleRadioGroup).Children(func() {
		section(c, locales.TagLocal())
		var rows []kit.Option
		var takes []func()
		for _, f := range k.Families(core.MT) {
			if f[0].Model != nil {
				o, take := g.modelOption(c, f)
				rows, takes = append(rows, o), append(takes, take)
			}
		}
		choices(c, rows, takes)
		section(c, locales.TagCloud())
		cloud, _ := k.Engine(core.MT, "cloud")
		on := k.Chosen(core.MT) == cloud.ID
		kit.OptionsCard(c).Children(func() {
			o := kit.Option{Key: cloud.ID, On: on, Title: shared.CloudName, Meta: locales.EngineCloudThanks()}
			if k.Recommended(cloud) {
				o.Tag, o.Accent = locales.TagRecommended(), true
			}
			if kit.Options(c, []kit.Option{o}) == 0 && !on {
				k.Choose(core.MT, cloud.ID)
			}
			kit.Caption(c, locales.CloudSendsText()).Margin(kit.Space(2), kit.Space(3), kit.Space(3))
		})
	})
}

func choices(c *ui.Context, rows []kit.Option, takes []func()) {
	kit.OptionsCard(c).Children(func() {
		if i := kit.Options(c, rows); i >= 0 && !rows[i].On {
			takes[i]()
		}
	})
}

func (g *Guide) modelsFolder(c *ui.Context) {
	k := g.core
	dir := k.ModelsDir()
	if dir == "" {
		return
	}
	pal := kit.Colors(c)
	mv := k.ModelsMoving()
	ui.Column(c).Gap(kit.Space(1)).Children(func() {
		section(c, locales.ModelsFolder())
		ui.Row(c).Gap(kit.Space(2)).AlignItems(ui.Center).Padding(0, 0, 0, kit.Space(1)).Children(func() {
			ui.Icon(c, assets.Folder).FontSize(kit.IconSizeSmall).TextColor(pal.InkMuted).Shrink(0)
			kit.Caption(c, dir).Grow(1).MinWidth(0).MaxLines(1).TruncateMiddle().Tooltip(dir)
			if !mv.Active && kit.Button(c, kit.Plain, kit.Small, nil, locales.ModelsFolderChange()).Clicked() {
				shared.ChangeModelsFolder(k, dir)
			}
		})
		if note := shared.ModelsMoveNote(c, mv); note != nil {
			note()
		}
	})
}

func section(c *ui.Context, s string) {
	ui.Text(c, s).FontSize(kit.TextCaption).FontWeight(kit.WeightBold).TextColor(kit.Colors(c).InkMuted).Margin(kit.Space(1), 0, 0, kit.Space(1))
}

func (g *Guide) systemOption(c *ui.Context) (kit.Option, func()) {
	k := g.core
	on := k.Chosen(core.ASR) == "apple"
	asr := k.ASR[k.Preferences().Src]
	desc := locales.EngineAppleDescription()
	switch asr {
	case "ready":
	case "error":
		desc = locales.AsrDownloadFailedNote()
	default:
		desc = locales.AsrFirstDownload()
	}
	o := kit.Option{Key: "apple", On: on, Title: locales.EngineApple(), Tag: locales.TagBuiltIn(), Meta: desc}
	if on {
		o.Action = func() { mark(c, 20, asr == "ready", asr == "preparing" || asr == "", asr == "error") }
	}
	return o, func() { k.Choose(core.ASR, "apple") }
}

func (g *Guide) modelOption(c *ui.Context, f []core.Engine) (kit.Option, func()) {
	k := g.core
	kind := f[0].Kind
	e := k.Suggested(f)
	if i := slices.IndexFunc(f, func(e core.Engine) bool { return e.ID == k.Chosen(kind) }); i >= 0 {
		e = f[i]
	}
	m := *e.Model
	st := k.ModelStatus(m.ID)
	if st.State == models.Downloading {
		c.After(250 * time.Millisecond)
	}
	take := func() {
		k.Choose(kind, m.ID)
		if st.State == models.Missing {
			k.Download(m.ID)
		}
	}
	o := kit.Option{Key: m.Family, On: k.Chosen(kind) == m.ID, Title: m.Family, Meta: m.Label + " · " + shared.ModelNote(m, st, k.Runs(m))}
	if k.Recommended(e) {
		o.Tag, o.Accent = locales.TagRecommended(), true
	}
	switch why := shared.DownloadError(st.Err); {
	case why != "" && st.State == models.Missing:
		o.Below = func() { kit.Warning(c, why).MaxLines(1).Tooltip(why) }
	case st.State == models.Downloading || st.State == models.Missing && st.Done > 0:
		total := cmp.Or(st.Total, m.Size)
		o.Below = func() {
			kit.OptionProgress(c, float64(st.Done)/float64(max(total, 1)), locales.Downloading(shared.Size(st.Done), shared.Size(total))).
				Padding(0, kit.ProgressEnd(st.State == models.Downloading), 0, 0)
		}
	case st.State == models.Verifying:
		o.Below = func() { kit.Caption(c, locales.Verifying()).MaxLines(1) }
	}
	label := locales.DownloadModel()
	if st.Err != nil && st.Done == 0 {
		label = locales.Retry()
	}
	switch st.State {
	case models.Missing:
		o.Action = func() {
			if kit.IconButton(c, kit.Plain, kit.Small, assets.Download, label).Clicked() {
				take()
			}
		}
	case models.Downloading:
		o.Action = func() {
			if kit.CancelButton(c, locales.Cancel()).Clicked() {
				k.CancelChoice(kind, m.ID)
			}
		}
	}
	return o, take
}

const (
	pipeCycle = 3200 * time.Millisecond
	toASR     = 0
	srcAt     = 420 * time.Millisecond
	toMT      = 720 * time.Millisecond
	tgtAt     = 1140 * time.Millisecond
)

var leave = kit.FadeQuick.Duration

func pipeline(now time.Time) (src, tgt int64, t time.Duration) {
	ms := now.UnixMilli()
	n := ms / pipeCycle.Milliseconds()
	t = time.Duration(ms%pipeCycle.Milliseconds()) * time.Millisecond
	src, tgt = n, n
	if t < srcAt {
		src--
	}
	if t < tgtAt {
		tgt--
	}
	return src, tgt, t
}

func pipeNext(t time.Duration) time.Duration {
	for _, at := range []time.Duration{srcAt - leave, srcAt, tgtAt - leave, tgtAt} {
		if at > t {
			return at - t
		}
	}
	return pipeCycle - t
}

func going(t, at time.Duration) bool { return t >= at-leave && t < at }

func (g *Guide) enginesStage(c *ui.Context, focus core.Kind) {
	k := g.core
	p := k.Preferences()
	src, tgt, t := pipeline(c.Now())
	c.After(pipeNext(t))
	mt := core.Engine{ID: k.Chosen(core.MT)}
	icon := assets.Cloud
	if mt.ID != "cloud" {
		icon = assets.Captions
	}
	asr := core.Engine{ID: k.Chosen(core.ASR)}
	where := locales.TagLocal()
	switch asr.ID {
	case core.QwenCloud, core.OpenAI:
		where = locales.TagCloud()
	case "":
		asr = k.Engines(core.ASR)[0]
	}
	pal := kit.Colors(c)
	ui.Column(c).Fill().Justify(ui.Center).Padding(kit.Space(6)).Children(func() {
		node(c, "heard", focus == core.ASR, 0, assets.Waves, shared.MacOr(locales.SystemAudioOnly(), locales.SourceAll()), "", func(lit bool) {
			ink := pal.Starlight.Alpha(.8)
			if !lit {
				ink = pal.Starlight.Alpha(.4)
			}
			kit.Levels(c, true, 14, ink).Size(120, 18)
		})
		flow(c, "to-asr", inTurn(toASR, srcAt))
		node(c, "asr", focus == core.ASR, g.flash(c, core.ASR), assets.Captions, shared.EngineName(asr), where, func(lit bool) {
			ink := pal.Starlight.Alpha(.94)
			if !lit {
				ink = pal.Starlight.Alpha(.5)
			}
			sentence(c, src, subtitle.Sample(p, src).Src, kit.TextBody, ink, going(t, srcAt), kit.Settle)
		})
		flow(c, "to-mt", inTurn(toMT, tgtAt))
		node(c, "mt", focus == core.MT, g.flash(c, core.MT), icon, shared.EngineName(mt), "", func(lit bool) {
			ink := pal.SubTgt
			if !lit {
				ink = pal.SubTgt.Alpha(.5)
			}
			sentence(c, tgt, subtitle.Sample(p, tgt).Tgt, kit.TextSection, ink, going(t, tgtAt), kit.Settle).FontWeight(kit.WeightBold)
		})
	})
}

const flashFor = 700 * time.Millisecond

type pick struct {
	id string
	at time.Time
}

func (g *Guide) flash(c *ui.Context, kind core.Kind) float32 {
	if g.picks == nil {
		g.picks = map[core.Kind]pick{}
	}
	id, now := g.core.Chosen(kind), c.Now()
	p, seen := g.picks[kind]
	if p.id != id {
		p = pick{id: id}
		if seen {
			p.at = now
		}
		g.picks[kind] = p
	}
	k := 1 - float32(now.Sub(p.at))/float32(flashFor)
	if p.at.IsZero() || k <= 0 {
		return 0
	}
	c.AnimationFrame()
	return k * k
}

var nodePadX = kit.Space(4)

const tintSize = 32

func node(c *ui.Context, key string, lit bool, flash float32, icon *ui.SVG, name, tag string, fn func(lit bool)) {
	pal := kit.Colors(c)
	row := ui.Row(c.Key(key)).Gap(kit.Space(3)).Padding(kit.Space(3), nodePadX).AlignItems(ui.Start).
		Radius(kit.RadiusField).Clip().Transition(kit.Grow())
	bg, edge, label, mark := pal.Glass, pal.GlassLine, pal.Starlight.Alpha(.4), pal.Lantern.Alpha(.5)
	if lit {
		bg, edge, label, mark = pal.Starlight.Alpha(.11), pal.Lantern.Alpha(.5), pal.Starlight.Alpha(.66), pal.Lantern
	}
	edge = row.AnimateColor("edge", edge, kit.Fade)
	if flash > 0 {
		edge = pal.Lantern.Alpha(.5 + .5*flash)
		row.Shadow(0, 0, 18*flash, 0, pal.Lantern.Alpha(.45*flash))
	}
	row.Background(row.AnimateColor("bg", bg, kit.Fade)).Border(1, edge)
	label, mark = row.AnimateColor("label", label, kit.Fade), row.AnimateColor("mark", mark, kit.Fade)
	row.Children(func() {
		tint(c, tintSize, func() { ui.Icon(c, icon).FontSize(kit.IconSizeNav).TextColor(mark) })
		ui.Column(c).Grow(1).MinWidth(0).Gap(kit.Space(1)).Children(func() {
			ui.Row(c).Gap(kit.Space(2)).AlignItems(ui.Center).Children(func() {
				ui.Text(c.Key(name), name).NoWrap().FontSize(kit.TextCaption).FontWeight(kit.WeightBold).TextColor(label).Transition(kit.Rise(0))
				if tag != "" {
					ui.Text(c, tag).NoWrap().FontSize(kit.TextMicro).TextColor(label).Background(pal.Glass).Radius(kit.Pill(16)).Padding(0, kit.Space(2))
				}
			})
			fn(lit)
		})
	})
}

func sentence(c *ui.Context, key any, s string, size float32, ink ui.Color, goes bool, after time.Duration) ui.Element {
	e := ui.Text(c.Key(key), s).FontSize(size).MaxLines(2).Transition(kit.RiseAfter(max(after, kit.Settle)))
	o := float32(1)
	if goes {
		o = 0
	}
	return e.TextColor(e.AnimateColor("ink", ink, kit.Fade)).Opacity(e.AnimateTo("going", o, kit.FadeQuick))
}

type light func(now time.Time) lightAt

type lightAt struct {
	shining  bool
	progress float32
	next     bool
	in       time.Duration
}

func shine(progress float32) lightAt { return lightAt{shining: true, progress: progress} }

func dark(in time.Duration) lightAt { return lightAt{next: true, in: in} }

func inTurn(from, to time.Duration) light {
	return func(now time.Time) lightAt {
		_, _, t := pipeline(now)
		switch {
		case t < from:
			return dark(from - t)
		case t >= to:
			return dark(pipeCycle - t + from)
		}
		return shine(float32(t-from) / float32(to-from))
	}
}

func leaving(at time.Time) light {
	return func(now time.Time) lightAt {
		d := now.Sub(at)
		switch {
		case at.IsZero() || d >= travel:
			return lightAt{}
		case d < 0:
			return dark(-d)
		}
		return shine(float32(d) / float32(travel))
	}
}

func flow(c *ui.Context, key string, at light) {
	still := c.Preferences().ReduceMotion
	pal := kit.Colors(c)
	x := nodePadX + tintSize/2
	ui.Box(c.Key(key)).Height(26).Width(2).Margin(0, 0, 0, x).AlignSelf(ui.Start).Background(pal.Starlight.Alpha(.16)).Transition(kit.Grow()).
		Draw(func(p *ui.Painter, r ui.Rect) {
			if still {
				return
			}
			l := at(p.Now())
			if !l.shining {
				if l.next {
					p.After(l.in)
				}
				return
			}
			k := l.progress
			k = k * k * (3 - 2*k)
			const d = 6
			head := r.Y + (r.H-d)*k
			p.Fill(ui.Rect{X: r.X, Y: r.Y, W: r.W, H: head - r.Y + d/2}, pal.Lantern.Alpha(.45*(1-k)), 1)
			p.Fill(ui.Rect{X: r.X + r.W/2 - d/2, Y: head, W: d, H: d}, pal.Lantern, d/2)
			p.After(16 * time.Millisecond)
		})
}
