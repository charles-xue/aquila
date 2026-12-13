package core

import (
	"context"
	"errors"
	"image"
	"sync"
	"testing"
	"time"

	"tomoru/internal/engine"
	"tomoru/internal/prefs"
	"tomoru/internal/translate"
	"tomoru/internal/usage"
)

type fakeWatcher struct {
	once    sync.Once
	done    chan struct{}
	err     error
	onEvent func(engine.Event)
}

func (w *fakeWatcher) Stop()                 { w.once.Do(func() { close(w.done) }) }
func (w *fakeWatcher) Done() <-chan struct{} { return w.done }
func (w *fakeWatcher) Err() error            { return w.err }

type askedTranslator struct {
	mu   sync.Mutex
	asks []translate.Request
}

func (a *askedTranslator) Translate(_ context.Context, r translate.Request, _ func(string)) (string, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.asks = append(a.asks, r)
	return "译文:" + r.Tgt, nil
}

func selectionCore(t *testing.T) (*Core, *fake, *[]*fakeWatcher, *askedTranslator) {
	var watchers []*fakeWatcher
	tr := &askedTranslator{}
	p := prefs.Default("zh-Hans")
	p.ASR = "apple"
	c, f := newCoreWith(t, p, func(d *Deps) {
		d.Translator = tr
		d.WatchSelection = func(_ string, onEvent func(engine.Event)) (Watcher, error) {
			w := &fakeWatcher{done: make(chan struct{}), onEvent: onEvent}
			watchers = append(watchers, w)
			return w, nil
		}
	})
	f.answers["selection-access"] = []engine.Event{{Type: engine.EventAccess, State: engine.AccessGranted}}
	return c, f, &watchers, tr
}

func TestSelectionWatch(t *testing.T) {
	c, f, watchers, _ := selectionCore(t)
	c.CheckSelectionAccess()
	if len(f.ran) != 0 {
		t.Fatal("checked access with selection translation off")
	}
	c.SetSelectionTranslate(true)
	f.flush(t, 1)
	if len(*watchers) != 1 || c.SelectionAccess != PermissionGranted || !c.Prefs.SelectionTranslate {
		t.Fatalf("%d watchers, access %q", len(*watchers), c.SelectionAccess)
	}
	w := (*watchers)[0]
	w.onEvent(engine.Event{Type: engine.EventSelection, Selected: "クラウド", X: 640, Y: 360})
	w.onEvent(engine.Event{Type: engine.EventDismiss, X: 10, Y: 20})
	f.flush(t, 2)
	if c.Selection.Text != "クラウド" || c.Selection.At != image.Pt(640, 360) || c.Selection.ID != 1 || c.Selection.Presses != 1 || c.Selection.Pressed != image.Pt(10, 20) {
		t.Fatalf("selection %+v", c.Selection)
	}
	c.SetSelectionTranslate(false)
	select {
	case <-w.Done():
	default:
		t.Fatal("the watcher kept running with selection translation off")
	}
	if c.Selection.Text != "" {
		t.Fatalf("kept the selection %+v", c.Selection)
	}
}

func TestSelectionWatchRestarts(t *testing.T) {
	was := selectionRestart
	selectionRestart = 0
	t.Cleanup(func() { selectionRestart = was })
	c, f, watchers, _ := selectionCore(t)
	c.SetSelectionTranslate(true)
	f.flush(t, 1)
	w := (*watchers)[0]
	w.err = errors.New("engine: exit status 2")
	close(w.done)
	for deadline := time.Now().Add(2 * time.Second); len(*watchers) < 2; f.flush(t, 1) {
		if time.Now().After(deadline) {
			t.Fatalf("not restarted: %d watchers, watcher %v", len(*watchers), c.watcher)
		}
	}
	if c.watcher != (*watchers)[1] {
		t.Errorf("watching with %v", c.watcher)
	}
}

func TestSelectionWatchLosesAccess(t *testing.T) {
	c, f, watchers, _ := selectionCore(t)
	c.SetSelectionTranslate(true)
	f.flush(t, 1)
	w := (*watchers)[0]
	f.answers["selection-access"] = []engine.Event{{Type: engine.EventAccess, State: engine.AccessUnknown}}
	w.err = &engine.Error{Code: "no-permission", Message: "off"}
	close(w.done)
	f.flush(t, 1)
	if c.SelectionAccess != PermissionDenied || c.watcher != nil {
		t.Fatalf("access %q, watcher %v", c.SelectionAccess, c.watcher)
	}
	f.flush(t, 1)
	if c.SelectionAccess != PermissionUnknown || c.watcher != nil || len(*watchers) != 1 {
		t.Fatalf("checked again: access %q, %d watchers", c.SelectionAccess, len(*watchers))
	}
}

func TestRequestSelectionAccess(t *testing.T) {
	c, f, watchers, _ := selectionCore(t)
	f.answers["selection-access"] = []engine.Event{{Type: engine.EventAccess, State: engine.AccessUnknown}}
	f.answers["request-selection-access"] = []engine.Event{{Type: engine.EventAccess, State: engine.AccessRelogin}}
	c.SetSelectionTranslate(true)
	f.flush(t, 1)
	c.RequestSelectionAccess()
	f.flush(t, 1)
	if got := f.ran[len(f.ran)-1]; got != "request-selection-access" {
		t.Fatalf("ran %v", f.ran)
	}
	if c.SelectionAccess != PermissionRelogin || len(*watchers) != 0 {
		t.Fatalf("access %q, %d watchers", c.SelectionAccess, len(*watchers))
	}
}

func TestLookUp(t *testing.T) {
	c, f, watchers, tr := selectionCore(t)
	c.SetSelectionTranslate(true)
	f.flush(t, 1)
	(*watchers)[0].onEvent(engine.Event{Type: engine.EventSelection, Selected: "チャプター7のボス戦", X: 5, Y: 6})
	f.flush(t, 1)
	c.LookUp()
	if !c.Lookup.Running || !c.Lookup.Open() || c.Lookup.At != image.Pt(5, 6) {
		t.Fatalf("looking up: %+v", c.Lookup)
	}
	f.flush(t, 1)
	if c.Lookup.Running || c.Lookup.Err != nil || c.Lookup.Text != "译文:zh" {
		t.Fatalf("looked up: %+v", c.Lookup)
	}
	if r := tr.asks[0]; !r.Written || r.Src != "" || r.Text != "チャプター7のボス戦" || len(r.Terms) != 0 {
		t.Fatalf("asked %+v", r)
	}
	c.SetImageTgt("en")
	f.flush(t, 1)
	if c.Lookup.Text != "译文:en" || c.Lookup.Src != "チャプター7のボス戦" {
		t.Fatalf("after changing the language: %+v", c.Lookup)
	}
	c.CloseLookup()
	if c.Lookup.Open() {
		t.Fatalf("still open: %+v", c.Lookup)
	}
}

func TestSelectionEngine(t *testing.T) {
	c, f, watchers, _ := selectionCore(t)
	c.Prefs.Onboarded = true
	c.SetSelectionTranslate(true)
	f.flush(t, 1)
	(*watchers)[0].onEvent(engine.Event{Type: engine.EventSelection, Selected: "ボス戦", X: 5, Y: 6})
	f.flush(t, 1)
	c.LookUp()
	f.flush(t, 1)
	if scene := c.Active(MT); c.Lookup.Via != scene {
		t.Fatalf("translated with %q, the scene's is %q", c.Lookup.Via, scene)
	}
	c.SetSelectionEngine("cloud-9b")
	f.flush(t, 1)
	if c.Prefs.SelectionMT != "cloud-9b" || c.Lookup.Via != "cloud-9b" || c.Lookup.Text == "" {
		t.Fatalf("chose %q: %+v", c.Prefs.SelectionMT, c.Lookup)
	}
	c.SetSelectionEngine("nowhere")
	if c.Prefs.SelectionMT != "cloud-9b" {
		t.Fatalf("chose an engine that isn't there: %q", c.Prefs.SelectionMT)
	}
	day := c.Usage().Day(usage.DayOf(time.Now()))
	if day.Selections != 2 || day.SelectedChars != 6 || day.Latency.Selection.N != 2 || day.Lines != 0 {
		t.Fatalf("counted %+v", day)
	}
	for _, u := range c.Usage().Days[0].Uses {
		if u.For != usage.ForSelections || u.ASR != "" {
			t.Fatalf("counted under %+v", u.Engines)
		}
	}
	c.SetSelectionEngine("")
	f.flush(t, 1)
	if c.Prefs.SelectionMT != "" || c.Lookup.Via != c.Active(MT) {
		t.Fatalf("back to the scene's: %q, %+v", c.Prefs.SelectionMT, c.Lookup)
	}
}
