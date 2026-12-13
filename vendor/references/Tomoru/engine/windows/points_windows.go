package main

// #include "engine_windows.h"
import "C"

import (
	"image"

	"tomoru-engine/display"
)

func points(r image.Rectangle) image.Rectangle {
	var ox, oy, dpi, least C.int
	C.tc_display_at(C.int(r.Min.X), C.int(r.Min.Y), C.int(r.Dx()), C.int(r.Dy()), &ox, &oy, &dpi, &least)
	return display.Display{Origin: image.Pt(int(ox), int(oy)), DPI: int(dpi), LeastDPI: int(least)}.Points(r)
}
