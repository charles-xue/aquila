package x11

// #cgo pkg-config: x11 xi gtk+-3.0
// #include <glib.h>
// #include "x11_linux.h"
import "C"

import (
	"errors"
	"image"
	"runtime"
)

var watching struct {
	found     func(text string, at image.Point)
	dismissed func(at image.Point)
	ended     string
}

func Usable() error {
	var why [256]C.char
	if C.tc_x11_usable(&why[0], C.int(len(why))) == 0 {
		return errors.New(C.GoString(&why[0]))
	}
	return nil
}

func Watch(found func(text string, at image.Point), dismissed func(at image.Point)) error {
	runtime.LockOSThread()
	watching.found, watching.dismissed = found, dismissed
	var why [256]C.char
	if C.tc_x11_start(&why[0], C.int(len(why))) == 0 {
		return errors.New(C.GoString(&why[0]))
	}
	for watching.ended == "" {
		C.g_main_context_iteration(nil, 1)
	}
	return errors.New(watching.ended)
}

//export tomoruX11Found
func tomoruX11Found(text *C.char, x, y C.int) {
	watching.found(C.GoString(text), image.Pt(int(x), int(y)))
}

//export tomoruX11Dismissed
func tomoruX11Dismissed(x, y C.int) { watching.dismissed(image.Pt(int(x), int(y))) }

//export tomoruX11Ended
func tomoruX11Ended(why *C.char) {
	if watching.ended == "" {
		watching.ended = C.GoString(why)
	}
}
