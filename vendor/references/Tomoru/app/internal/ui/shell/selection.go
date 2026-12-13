package shell

import (
	"image"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/ui"

	"tomoru/internal/ui/assets"
	"tomoru/internal/ui/kit"
	"tomoru/internal/ui/lookup"
	"tomoru/internal/ui/shared"
	"tomoru/locales"
)

const (
	pickSize = 32
	pickGap  = 8
)

type picker struct {
	win *mygo.Window
	at  image.Point
}

func (s *Shell) GuideAccessibility() { kit.GuideAccessibility() }

func (s *Shell) syncSelection() {
	sel := s.core.Selection
	if sel.Presses != s.presses {
		s.presses = sel.Presses
		if p := s.pick; p != nil {
			if !contains(p.win.Bounds(), point(sel.Pressed)) {
				s.closePick()
			}
		}
	}
	if sel.ID != s.picked {
		s.picked = sel.ID
		s.closePick()
		if sel.Text != "" && s.lookup == nil {
			s.showPick(sel.At)
		}
	}
	if s.lookup != nil && !s.core.Lookup.Open() {
		s.lookup.Close()
	}
}

func point(p image.Point) mygo.Point { return mygo.Point{X: p.X, Y: p.Y} }

func contains(r mygo.Rectangle, p mygo.Point) bool {
	return p.X >= r.X && p.X < r.X+r.Width && p.Y >= r.Y && p.Y < r.Y+r.Height
}

func pickPlace(at mygo.Point, work mygo.Rectangle) (x, y int) {
	x = max(work.X, min(at.X+pickGap, work.X+work.Width-pickSize))
	y = at.Y + pickGap
	if y+pickSize > work.Y+work.Height {
		y = at.Y - pickGap - pickSize
	}
	return x, max(work.Y, y)
}

func (s *Shell) showPick(pt image.Point) {
	at := point(pt)
	x, y := pickPlace(at, mygo.Screen.DisplayNearestPoint(at).WorkArea)
	p := &picker{at: pt}
	p.win = mygo.NewWindow(mygo.WindowOptions{Title: locales.SelectionButton(), Position: &mygo.Point{X: x, Y: y}, Width: pickSize, Height: pickSize,
		UseContentSize: true, Panel: true, AlwaysOnTop: true, SkipTaskbar: true, Frameless: true, Transparent: true, Hidden: true,
		DisableResize: true, DisableShadow: true, Content: ui.View(func(c *ui.Context) { s.pickView(c, p) })})
	s.pick = p
	p.win.OnClosed(func() {
		if s.pick == p {
			s.pick = nil
		}
	})
	p.win.ShowInactive()
}

func (s *Shell) closePick() {
	if p := s.pick; p != nil {
		s.pick = nil
		p.win.Close()
	}
}

func (s *Shell) pickView(c *ui.Context, p *picker) {
	c.Root().Background(ui.Transparent)
	if kit.PickButton(c, assets.Languages, locales.SelectionButton()).Clicked() {
		at := p.at
		s.closePick()
		s.core.LookUp()
		s.openLookup(at)
	}
}

func (s *Shell) openLookup(pt image.Point) {
	if s.lookup != nil {
		s.lookup.Close()
	}
	at := point(pt)
	r := mygo.Rectangle{X: at.X, Y: at.Y, Width: 1, Height: 1}
	x, y, _ := cardPlace(r, false, lookup.Width, lookup.Height, mygo.Screen.DisplayNearestPoint(at).WorkArea)
	var win *mygo.Window
	d := lookup.New(s.core, func() { win.Close() })
	win = mygo.NewWindow(mygo.WindowOptions{Title: locales.SelectionTitle(), Position: &mygo.Point{X: x, Y: y}, Width: lookup.Width, Height: lookup.Height,
		UseContentSize: true, Panel: true, Transparent: shared.PanelsSquare, CornerRadius: shared.PanelRadius(), TitleBarStyle: mygo.TitleBarHidden, HideWindowButtons: true,
		DisableMinimize: true, DisableMaximize: true, DisableFullScreen: true, Content: ui.View(d.View)})
	s.lookup = win
	win.OnBlur(func() {
		mygo.RunOnMain(func() {
			if s.lookup == win && mygo.FocusedWindow() == nil {
				win.Close()
			}
		})
	})
	win.OnClosed(func() {
		if s.lookup == win {
			s.lookup = nil
			s.core.CloseLookup()
		}
	})
}
