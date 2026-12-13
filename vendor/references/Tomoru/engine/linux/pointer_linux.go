package main

import (
	"errors"
	"image"
	"log"
	"os"
	"sync/atomic"

	"tomoru-engine-shared"
	"tomoru-engine/gnome"
	"tomoru-engine/plasma"
)

type follower struct {
	access func(request bool) (shared.Access, error)
	follow func(moved func(at image.Point)) error
	stop   func()
}

var errSeesPointer = errors.New("under X11 the app sees the pointer itself")

var following atomic.Pointer[follower]

func pointerDesktop() follower {
	switch {
	case os.Getenv("WAYLAND_DISPLAY") == "":
		return follower{access: func(bool) (shared.Access, error) { return shared.AccessDenied, errSeesPointer }}
	case gnome.Present():
		return follower{access: gnomeAccess(gnome.PointerSince), follow: gnome.Follow, stop: gnome.Unfollow}
	}
	return follower{access: usable(plasma.KWinUsable), follow: plasma.Follow, stop: plasma.Stop}
}

func pointerAccess(request bool) shared.Access {
	state, err := pointerDesktop().access(request)
	if err != nil {
		log.Printf("pointer: %v", err)
	}
	return state
}

func followPointer(moved func(at image.Point)) error {
	f := pointerDesktop()
	if f.follow == nil {
		return errSeesPointer
	}
	following.Store(&f)
	return f.follow(moved)
}

func stopFollowing() {
	if f := following.Load(); f != nil {
		f.stop()
	}
}
