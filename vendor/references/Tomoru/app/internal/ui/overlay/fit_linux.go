package overlay

import "github.com/egoist/mygo"

const fitsWindow = true

func hasChildWindows(*mygo.Window) bool { return false }

func anchorBottomLeft(*mygo.Window) {}
