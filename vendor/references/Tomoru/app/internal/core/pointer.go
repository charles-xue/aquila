package core

import (
	"errors"
	"image"
	"log"
	"sync/atomic"
	"time"

	"tomoru/internal/engine"
)

type PointerService struct {
	PointerAccess   Permission
	pointerWanted   bool
	pointerChecking bool
	pointerAsking   bool
	pointerAsks     int
	pointerChecked  time.Time
	follower        Watcher
	followerLive    *atomic.Bool
	follow          func(bin string, onEvent func(engine.Event)) (Watcher, error)
	pointerAt       atomic.Uint64
	pointerSeen     atomic.Bool
}

func (s *PointerService) PointerAt() (image.Point, bool) {
	if !s.pointerSeen.Load() {
		return image.Point{}, false
	}
	at := s.pointerAt.Load()
	return image.Pt(int(int32(at>>32)), int(int32(at))), true
}

func (s *PointerService) movedTo(x, y int) {
	s.pointerAt.Store(uint64(uint32(int32(x)))<<32 | uint64(uint32(int32(y))))
	s.pointerSeen.Store(true)
}

func (s *PointerService) PointerPending() bool {
	return s.pointerWanted && s.PointerAccess == PermissionUnchecked
}

func (s *PointerService) PointerNeedsSetUp() bool {
	return s.PointerAccess == PermissionUnknown || s.PointerAccess == PermissionRelogin
}

func (c *Core) FollowPointer() {
	c.pointerWanted = true
	c.CheckPointerAccess()
}

func (c *Core) CheckPointerAccess() {
	if !c.pointerWanted || c.pointerChecking || c.pointerAsking || time.Since(c.pointerChecked) < RefreshEvery {
		return
	}
	c.pointerChecked, c.pointerChecking = time.Now(), true
	asks := c.pointerAsks
	c.ask(10*time.Second, func(evs []engine.Event) {
		c.pointerChecking = false
		if asks == c.pointerAsks {
			c.setPointerAccess(evs)
		}
	}, "pointer-access")
}

func (c *Core) RequestPointerAccess() {
	if c.pointerAsking {
		return
	}
	c.pointerAsking = true
	c.pointerAsks++
	c.changed()
	c.ask(10*time.Second, func(evs []engine.Event) {
		c.pointerAsking = false
		c.setPointerAccess(evs)
	}, "request-pointer-access")
}

func (c *Core) setPointerAccess(evs []engine.Event) {
	c.pointerChecked = time.Now()
	c.PointerAccess = PermissionDenied
	if len(evs) > 0 {
		c.PointerAccess = Permission(evs[len(evs)-1].State)
	}
	c.syncPointerFollow()
}

func (c *Core) syncPointerFollow() {
	want := c.pointerWanted && c.Running && c.PointerAccess == PermissionGranted
	switch {
	case want && c.follower == nil:
		c.startPointerFollow()
	case !want:
		c.stopPointerFollow()
	}
}

func (c *Core) stopPointerFollow() {
	if c.follower == nil {
		return
	}
	c.followerLive.Store(false)
	c.follower.Stop()
	c.follower = nil
	c.pointerSeen.Store(false)
}

func (c *Core) startPointerFollow() {
	if c.follow == nil || c.work.ctx.Err() != nil {
		return
	}
	bin, err := c.deps.EnginePath()
	live := new(atomic.Bool)
	live.Store(true)
	var w Watcher
	if err == nil {
		w, err = c.follow(bin, func(ev engine.Event) {
			if ev.Type == engine.EventPointer && live.Load() {
				c.movedTo(ev.X, ev.Y)
			}
		})
	}
	if err != nil {
		log.Println("pointer:", err)
		return
	}
	c.follower, c.followerLive = w, live
	c.work.Go(func() {
		select {
		case <-w.Done():
		case <-c.work.ctx.Done():
			w.Stop()
			<-w.Done()
		}
		live.Store(false)
		c.work.Post(func() {
			if c.follower != w {
				return
			}
			c.follower = nil
			c.pointerSeen.Store(false)
			var stopped *engine.Error
			if err := w.Err(); errors.As(err, &stopped) && stopped.Code == "no-permission" {
				c.PointerAccess = PermissionDenied
				c.pointerChecked = time.Time{}
				c.CheckPointerAccess()
			} else {
				log.Println("pointer: the follower stopped:", err)
				c.work.Go(func() {
					select {
					case <-time.After(selectionRestart):
						c.work.Post(c.syncPointerFollow)
					case <-c.work.ctx.Done():
					}
				})
			}
			c.changed()
		})
	})
}
