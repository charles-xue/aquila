package plasma

// #cgo pkg-config: wayland-client gio-2.0
// #include <glib.h>
// #include "plasma_linux.h"
import "C"

import (
	"errors"
	"image"
	"runtime"
)

var watching struct {
	found     func(text string, at image.Point)
	dismissed func(at image.Point)
	moved     func(at image.Point)
	ended     string
}

func Usable() error {
	var why [256]C.char
	if C.tc_plasma_usable(&why[0], C.int(len(why))) == 0 {
		return errors.New(C.GoString(&why[0]))
	}
	return nil
}

func serve(start func(why *C.char, n C.int) C.int) error {
	runtime.LockOSThread()
	var why [256]C.char
	if start(&why[0], C.int(len(why))) == 0 {
		return errors.New(C.GoString(&why[0]))
	}
	for watching.ended == "" {
		C.g_main_context_iteration(nil, 1)
	}
	return errors.New(watching.ended)
}

func Watch(found func(text string, at image.Point), dismissed func(at image.Point)) error {
	watching.found, watching.dismissed = found, dismissed
	return serve(func(why *C.char, n C.int) C.int { return C.tc_plasma_start(why, n) })
}

func KWinUsable() error {
	var why [256]C.char
	if C.tc_kwin_usable(&why[0], C.int(len(why))) == 0 {
		return errors.New(C.GoString(&why[0]))
	}
	return nil
}

func Follow(moved func(at image.Point)) error {
	watching.moved = moved
	return serve(func(why *C.char, n C.int) C.int { return C.tc_kwin_follow(why, n) })
}

//export tomoruPlasmaFound
func tomoruPlasmaFound(text *C.char, x, y C.int) {
	watching.found(C.GoString(text), image.Pt(int(x), int(y)))
}

//export tomoruPlasmaDismissed
func tomoruPlasmaDismissed(x, y C.int) { watching.dismissed(image.Pt(int(x), int(y))) }

//export tomoruPlasmaMoved
func tomoruPlasmaMoved(x, y C.int) { watching.moved(image.Pt(int(x), int(y))) }

//export tomoruPlasmaEnded
func tomoruPlasmaEnded(why *C.char) {
	if watching.ended == "" {
		watching.ended = C.GoString(why)
	}
}

func Stop() { C.tc_plasma_stop() }
