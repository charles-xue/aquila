package core

import (
	"errors"
	"image"
	"slices"
	"testing"
	"time"

	"tomoru/internal/engine"
	"tomoru/internal/prefs"
)

func pointerCore(t *testing.T) (*Core, *fake, *[]*fakeWatcher) {
	var followers []*fakeWatcher
	p := prefs.Default("zh-Hans")
	p.ASR = "apple"
	c, f := newCoreWith(t, p, func(d *Deps) {
		d.WatchPointer = func(_ string, onEvent func(engine.Event)) (Watcher, error) {
			w := &fakeWatcher{done: make(chan struct{}), onEvent: onEvent}
			followers = append(followers, w)
			return w, nil
		}
	})
	f.answers["pointer-access"] = []engine.Event{{Type: engine.EventAccess, State: engine.AccessGranted}}
	return c, f, &followers
}

func TestFollowPointer(t *testing.T) {
	c, f, followers := pointerCore(t)
	c.CheckPointerAccess()
	if len(f.ran) != 0 {
		t.Fatal("checked access with nothing asking for the pointer")
	}
	if _, ok := c.PointerAt(); ok {
		t.Fatal("a pointer before following it")
	}
	c.FollowPointer()
	f.flush(t, 1)
	if len(*followers) != 0 || c.PointerAccess != PermissionGranted || c.PointerNeedsSetUp() {
		t.Fatalf("%d followers while not translating, access %q", len(*followers), c.PointerAccess)
	}
	c.Running = true
	c.onStarted()
	if len(*followers) != 1 {
		t.Fatalf("%d followers while translating", len(*followers))
	}
	w := (*followers)[0]
	if _, ok := c.PointerAt(); ok {
		t.Fatal("a pointer before the engine told one")
	}
	w.onEvent(engine.Event{Type: engine.EventPointer, X: -1280, Y: 900})
	if at, ok := c.PointerAt(); !ok || at != image.Pt(-1280, 900) {
		t.Fatalf("pointer %v %v", at, ok)
	}
	w.err = &engine.Error{Code: "no-permission", Message: "the extension stopped"}
	f.answers["pointer-access"] = []engine.Event{{Type: engine.EventAccess, State: engine.AccessRelogin}}
	close(w.done)
	f.flush(t, 1)
	if _, ok := c.PointerAt(); ok || c.follower != nil || c.PointerAccess != PermissionDenied {
		t.Fatalf("kept following: ok %v, follower %v, access %q", ok, c.follower, c.PointerAccess)
	}
	w.onEvent(engine.Event{Type: engine.EventPointer, X: 1, Y: 2})
	if _, ok := c.PointerAt(); ok {
		t.Fatal("took a pointer from a stopped follower")
	}
	f.flush(t, 1)
	if c.PointerAccess != PermissionRelogin || !c.PointerNeedsSetUp() || len(*followers) != 1 {
		t.Fatalf("checked again: access %q, %d followers", c.PointerAccess, len(*followers))
	}
}

func TestFollowPointerRestarts(t *testing.T) {
	was := selectionRestart
	selectionRestart = 0
	t.Cleanup(func() { selectionRestart = was })
	c, f, followers := pointerCore(t)
	c.Running = true
	c.FollowPointer()
	f.flush(t, 1)
	w := (*followers)[0]
	w.err = errors.New("engine: exit status 2")
	close(w.done)
	for deadline := time.Now().Add(2 * time.Second); len(*followers) < 2; f.flush(t, 1) {
		if time.Now().After(deadline) {
			t.Fatalf("not restarted: %d followers", len(*followers))
		}
	}
	if c.follower != (*followers)[1] {
		t.Errorf("following with %v", c.follower)
	}
}

func TestRequestPointerAccess(t *testing.T) {
	c, f, followers := pointerCore(t)
	f.answers["pointer-access"] = []engine.Event{{Type: engine.EventAccess, State: engine.AccessUnknown}}
	f.answers["request-pointer-access"] = []engine.Event{{Type: engine.EventAccess, State: engine.AccessRelogin}}
	c.FollowPointer()
	f.flush(t, 1)
	if !c.PointerNeedsSetUp() {
		t.Fatalf("access %q needs no setting up", c.PointerAccess)
	}
	c.RequestPointerAccess()
	f.flush(t, 1)
	if got := f.ran[len(f.ran)-1]; got != "request-pointer-access" {
		t.Fatalf("ran %v", f.ran)
	}
	if c.PointerAccess != PermissionRelogin || len(*followers) != 0 {
		t.Fatalf("access %q, %d followers", c.PointerAccess, len(*followers))
	}
}

func TestStopFollowingWithTranslation(t *testing.T) {
	c, f, followers := pointerCore(t)
	c.Running = true
	c.FollowPointer()
	f.flush(t, 1)
	w := (*followers)[0]
	w.onEvent(engine.Event{Type: engine.EventPointer, X: 10, Y: 20})
	c.onStopped()
	c.Running = false
	select {
	case <-w.done:
	default:
		t.Fatal("still following after translation stopped")
	}
	w.onEvent(engine.Event{Type: engine.EventPointer, X: 30, Y: 40})
	if at, ok := c.PointerAt(); ok {
		t.Fatalf("kept a pointer %v from the stopped follower", at)
	}
	c.Running = true
	c.onStarted()
	if len(*followers) != 2 || c.follower != (*followers)[1] {
		t.Fatalf("%d followers after starting again", len(*followers))
	}
}

func TestRequestPointerAccessDuringCheck(t *testing.T) {
	c, f, _ := pointerCore(t)
	f.answers["pointer-access"] = []engine.Event{{Type: engine.EventAccess, State: engine.AccessUnknown}}
	f.answers["request-pointer-access"] = []engine.Event{{Type: engine.EventAccess, State: engine.AccessRelogin}}
	c.FollowPointer()
	c.RequestPointerAccess()
	f.flush(t, 2)
	if !slices.Contains(f.ran, "request-pointer-access") {
		t.Fatalf("a check in flight dropped the request: ran %v", f.ran)
	}
	if c.PointerAccess != PermissionRelogin {
		t.Fatalf("access %q, want the request's answer", c.PointerAccess)
	}
}
