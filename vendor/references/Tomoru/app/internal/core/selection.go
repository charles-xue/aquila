package core

import (
	"context"
	"errors"
	"image"
	"log"
	"time"
	"unicode/utf8"

	"tomoru/internal/engine"
	"tomoru/internal/models"
	"tomoru/internal/translate"
)

var selectionRestart = 5 * time.Second

type Watcher interface {
	Stop()
	Done() <-chan struct{}
	Err() error
}

type SelectionView struct {
	Text    string
	At      image.Point
	ID      int
	Pressed image.Point
	Presses int
}

type LookupView struct {
	Src     string
	Text    string
	At      image.Point
	Running bool
	Err     error
	Via     string
	run     int
}

func (v LookupView) Open() bool { return v.Src != "" }

type SelectionService struct {
	Selection         SelectionView
	Lookup            LookupView
	SelectionAccess   Permission
	selectionChecking bool
	selectionChecked  time.Time
	watcher           Watcher
	lookupCancel      context.CancelFunc
	watch             func(bin string, onEvent func(engine.Event)) (Watcher, error)
}

func (c *Core) SetSelectionTranslate(on bool) {
	if on == c.Prefs.SelectionTranslate {
		return
	}
	c.Prefs.SelectionTranslate = on
	c.settingsChanged()
	if !on {
		c.syncSelectionWatch()
		return
	}
	c.selectionChecked = time.Time{}
	c.CheckSelectionAccess()
}

func (c *Core) CheckSelectionAccess() {
	if !c.Prefs.SelectionTranslate || c.selectionChecking || time.Since(c.selectionChecked) < RefreshEvery {
		return
	}
	c.selectionChecked, c.selectionChecking = time.Now(), true
	c.ask(10*time.Second, func(evs []engine.Event) { c.selectionChecking = false; c.setSelectionAccess(evs) }, "selection-access")
}

func (c *Core) RequestSelectionAccess() {
	if c.selectionChecking {
		return
	}
	c.selectionChecking = true
	c.changed()
	c.ask(10*time.Second, func(evs []engine.Event) { c.selectionChecking = false; c.setSelectionAccess(evs) }, "request-selection-access")
}

func (c *Core) setSelectionAccess(evs []engine.Event) {
	c.selectionChecked = time.Now()
	c.SelectionAccess = PermissionDenied
	if len(evs) > 0 {
		c.SelectionAccess = Permission(evs[len(evs)-1].State)
	}
	c.syncSelectionWatch()
}

func (c *Core) syncSelectionWatch() {
	want := c.Prefs.SelectionTranslate && c.SelectionAccess == PermissionGranted
	switch {
	case want && c.watcher == nil:
		c.startSelectionWatch()
	case !want && c.watcher != nil:
		c.watcher.Stop()
		c.watcher = nil
		c.Selection = SelectionView{ID: c.Selection.ID + 1, Presses: c.Selection.Presses}
		c.changed()
	}
}

func (c *Core) startSelectionWatch() {
	if c.watch == nil || c.work.ctx.Err() != nil {
		return
	}
	bin, err := c.deps.EnginePath()
	var w Watcher
	if err == nil {
		w, err = c.watch(bin, func(ev engine.Event) { c.work.Post(func() { c.selectionEvent(ev) }) })
	}
	if err != nil {
		log.Println("selection:", err)
		return
	}
	c.watcher = w
	c.work.Go(func() {
		select {
		case <-w.Done():
		case <-c.work.ctx.Done():
			w.Stop()
			<-w.Done()
		}
		c.work.Post(func() {
			if c.watcher != w {
				return
			}
			c.watcher = nil
			var stopped *engine.Error
			if err := w.Err(); errors.As(err, &stopped) && stopped.Code == "no-permission" {
				c.SelectionAccess = PermissionDenied
				c.selectionChecked = time.Time{}
				c.CheckSelectionAccess()
			} else {
				log.Println("selection: the watcher stopped:", err)
				c.work.Go(func() {
					select {
					case <-time.After(selectionRestart):
						c.work.Post(c.syncSelectionWatch)
					case <-c.work.ctx.Done():
					}
				})
			}
			c.changed()
		})
	})
}

func (c *Core) selectionEvent(ev engine.Event) {
	at := image.Pt(ev.X, ev.Y)
	switch ev.Type {
	case engine.EventSelection:
		c.Selection.Text, c.Selection.At = ev.Selected, at
		c.Selection.ID++
	case engine.EventDismiss:
		c.Selection.Pressed = at
		c.Selection.Presses++
	default:
		return
	}
	c.changed()
}

func (c *Core) SelectionEngine() string { return c.Prefs.SelectionMT }

func (c *Core) SetSelectionEngine(id string) {
	if _, ok := c.Engine(MT, id); id == c.Prefs.SelectionMT || id != "" && !ok {
		return
	}
	c.Prefs.SelectionMT = id
	c.settingsChanged()
	c.RetryLookup()
}

func (c *Core) selectionVia() string {
	if c.Prefs.SelectionMT != "" {
		return c.Prefs.SelectionMT
	}
	return c.Active(MT)
}

func (c *Core) LookUp() {
	if c.Selection.Text == "" {
		return
	}
	c.translateLookup(c.Selection.Text, c.Selection.At)
}

func (c *Core) LookUpText(src string) {
	if src != "" {
		c.translateLookup(src, image.Point{})
	}
}

func (c *Core) RetryLookup() {
	if c.Lookup.Open() {
		c.translateLookup(c.Lookup.Src, c.Lookup.At)
	}
}

func (c *Core) translateLookup(src string, at image.Point) {
	if c.work.ctx.Err() != nil {
		return
	}
	c.stopLookup()
	id, was := c.selectionVia(), c.Lookup.Via
	run := c.Lookup.run + 1
	c.Lookup = LookupView{Src: src, At: at, Running: true, Via: id, run: run}
	if _, local := models.ByID(was); local && was != id {
		c.releaseServer()
	}
	defer c.changed()
	ready, err := c.retranslator(id)
	if err != nil {
		c.Lookup.Running, c.Lookup.Err = false, err
		return
	}
	tgt := c.ImageTgt()
	ctx, cancel := context.WithCancel(c.work.ctx)
	c.lookupCancel = cancel
	c.work.Go(func() {
		defer cancel()
		var text string
		var spent tokens
		start := time.Now()
		ctx := spent.count(ctx)
		tr, err := ready(ctx)
		if err == nil {
			text, err = tr.Translate(ctx, translate.Request{Tgt: tgt, Text: src, Written: true}, func(s string) {
				c.work.Post(func() {
					if c.Lookup.run == run && c.Lookup.Running && ctx.Err() == nil {
						c.Lookup.Text = s
						c.changed()
					}
				})
			})
		}
		cancelled := ctx.Err() != nil
		c.work.Post(func() {
			if c.Lookup.run != run || cancelled {
				return
			}
			c.Lookup.Text, c.Lookup.Err, c.Lookup.Running = text, err, false
			c.lookupCancel = nil
			if err != nil {
				log.Println("lookup:", id, err)
			} else {
				c.selectionTranslated(id, utf8.RuneCountInString(src), spent.used(), time.Since(start))
			}
			c.changed()
		})
	})
}

func (c *Core) CloseLookup() {
	if !c.Lookup.Open() {
		return
	}
	c.stopLookup()
	via := c.Lookup.Via
	c.Lookup = LookupView{run: c.Lookup.run + 1}
	if _, local := models.ByID(via); local {
		c.releaseServer()
	}
	c.changed()
}

func (c *Core) onDemandServer() bool {
	_, local := models.ByID(c.Lookup.Via)
	return c.ImageService.usesServer() || local && c.Lookup.Open()
}

func (c *Core) lookupTranslating() string {
	if _, local := models.ByID(c.Lookup.Via); local && c.Lookup.Running {
		return c.Lookup.Via
	}
	return ""
}

func (c *Core) stopLookup() {
	if c.lookupCancel != nil {
		c.lookupCancel()
		c.lookupCancel = nil
	}
}
