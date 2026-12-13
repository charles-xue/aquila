package overlay

import (
	"os"

	"github.com/ebitengine/purego"
	"github.com/egoist/mygo"
)

func toolWindow(w *mygo.Window) {
	gtk, err := purego.Dlopen("libgtk-3.so.0", purego.RTLD_NOW|purego.RTLD_GLOBAL)
	if err != nil {
		return
	}
	var setAcceptFocus func(window uintptr, accept int32)
	purego.RegisterLibFunc(&setAcceptFocus, gtk, "gtk_window_set_accept_focus")
	setAcceptFocus(w.NativeHandle(), 0)
}

var pointerUnseen = os.Getenv("WAYLAND_DISPLAY") != ""

func isWaylandWindow() bool {
	gdk, err := purego.Dlopen("libgdk-3.so.0", purego.RTLD_NOW|purego.RTLD_GLOBAL)
	if err != nil {
		return false
	}
	gobject, err := purego.Dlopen("libgobject-2.0.so.0", purego.RTLD_NOW|purego.RTLD_GLOBAL)
	if err != nil {
		return false
	}
	if _, err := purego.Dlsym(gdk, "gdk_wayland_display_get_type"); err != nil {
		return false
	}
	var defaultDisplay, waylandDisplayType func() uintptr
	var isA func(instance, gtype uintptr) int32
	purego.RegisterLibFunc(&defaultDisplay, gdk, "gdk_display_get_default")
	purego.RegisterLibFunc(&waylandDisplayType, gdk, "gdk_wayland_display_get_type")
	purego.RegisterLibFunc(&isA, gobject, "g_type_check_instance_is_a")
	d := defaultDisplay()
	return d != 0 && isA(d, waylandDisplayType()) != 0
}
