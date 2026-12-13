package display

import (
	"image"
	"testing"
)

func TestPoints(t *testing.T) {
	for _, c := range []struct {
		name string
		d    Display
		px   image.Rectangle
		want image.Rectangle
	}{
		{"one display at 100%", Display{image.Pt(0, 0), 96, 96}, image.Rect(266, 187, 566, 337), image.Rect(266, 187, 566, 337)},
		{"150% main display", Display{image.Pt(0, 0), 144, 96}, image.Rect(1500, 300, 1800, 450), image.Rect(1000, 200, 1200, 300)},
		{"100% display right of a 150% one", Display{image.Pt(3840, 0), 96, 96}, image.Rect(4000, 100, 4300, 250), image.Rect(4000, 100, 4300, 250)},
		{"150% display right of a 200% one", Display{image.Pt(3840, 0), 144, 144}, image.Rect(4128, 144, 4128, 144), image.Rect(2752, 96, 2752, 96)},
		{"200% display left of a 150% one", Display{image.Pt(-3840, -360), 192, 144}, image.Rect(-3840, -360, -3456, -168), image.Rect(-2560, -240, -2368, -144)},
	} {
		if got := c.d.Points(c.px); got != c.want {
			t.Errorf("%s: %v, want %v", c.name, got, c.want)
		}
	}
}
