package main

import (
	"image"
	"log"
	"os"
	"strings"

	"tomoru-engine-shared"
	"tomoru-engine/gnome"
	"tomoru-engine/plasma"
	"tomoru-engine/x11"
)

type desktop struct {
	access func(request bool) (shared.Access, error)
	watch  func(found func(text string, at image.Point), dismissed func(at image.Point)) error
	stop   func()
}

func usable(check func() error) func(bool) (shared.Access, error) {
	return func(bool) (shared.Access, error) {
		if err := check(); err != nil {
			return shared.AccessDenied, err
		}
		return shared.AccessGranted, nil
	}
}

func gnomeAccess(since float64) func(bool) (shared.Access, error) {
	return func(request bool) (shared.Access, error) { return gnome.Access(request, since) }
}

func current() desktop {
	switch {
	case os.Getenv("WAYLAND_DISPLAY") == "":
		return desktop{access: usable(x11.Usable), watch: x11.Watch}
	case gnome.Present():
		return desktop{access: gnomeAccess(gnome.SelectionSince), watch: gnome.Watch, stop: gnome.Stop}
	}
	return desktop{access: usable(plasma.Usable), watch: plasma.Watch, stop: plasma.Stop}
}

func selectionAccess(request bool) shared.Access {
	state, err := current().access(request)
	if err != nil {
		log.Printf("selection: %v", err)
	}
	return state
}

func watchSelection(found func(text string, at image.Point), dismissed func(at image.Point)) error {
	return current().watch(func(text string, at image.Point) {
		if !masked(text) {
			found(text, at)
		}
	}, dismissed)
}

func stopWatching() {
	if stop := current().stop; stop != nil {
		stop()
	}
}

func masked(s string) bool {
	return strings.TrimFunc(s, func(r rune) bool { return r == '•' || r == '●' }) == ""
}
