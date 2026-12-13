package kit

import (
	"math"
	"strconv"
	"strings"

	"github.com/egoist/mygo/ui"

	"tomoru/internal/ui/assets"
)

const (
	rowHeight     = 52
	rowHeightNote = 64
)

const ControlWidth = 220

const (
	segmentHeight = 28
	trackInset    = 4
	trackHeight   = segmentHeight + 2*trackInset
)

var rowGap = Space(3)

func ControlCardWidth(c *ui.Context, labels ...string) float32 {
	w := float32(0)
	for _, l := range labels {
		lw, _ := c.MeasureText(0, ui.Span{Text: l, Size: TextBody})
		w = max(w, lw)
	}
	return float32(math.Ceil(float64(2*cardPadX + 2*cardBorder + w + rowGap + ControlWidth)))
}

func Control(c *ui.Context, fn func()) ui.Element {
	return ui.Row(c).Width(ControlWidth).Shrink(0).AlignItems(ui.Center).Children(fn)
}

func SettingRow(c *ui.Context, i int, label, desc string, control func()) ui.Element {
	return settingRow(c, i, label, desc, false, control, nil)
}

func SettingRowOff(c *ui.Context, i int, label, desc string, off bool, control func()) ui.Element {
	return settingRow(c, i, label, desc, off, control, nil)
}

func SettingRowUnder(c *ui.Context, i int, label, desc string, control, under func()) ui.Element {
	return settingRow(c, i, label, desc, false, control, under)
}

func settingRow(c *ui.Context, i int, label, desc string, off bool, control, under func()) ui.Element {
	p := Colors(c)
	h := float32(rowHeight)
	if label != "" && desc != "" {
		h = rowHeightNote
	}
	ink := p.Ink
	if off {
		ink = p.Faint
	}
	col := ui.Column(c).Disabled(off)
	if i > 0 {
		col = col.BorderWidth(1, 0, 0).BorderColor(p.LineSoft)
	}
	return col.Children(func() {
		ui.Row(c).Height(h).Gap(rowGap).AlignItems(ui.Center).Children(func() {
			ui.Column(c).Grow(1).MinWidth(0).Gap(Space(1)).Children(func() {
				if label != "" {
					ui.Text(c, label).FontSize(TextBody).TextColor(ink).MaxLines(1)
				}
				if desc != "" {
					ui.Text(c, desc).FontSize(TextCaption).TextColor(p.InkMuted).MaxLines(1).Tooltip(desc)
				}
			})
			if control != nil {
				control()
			}
		})
		if under != nil {
			ui.Column(c).Gap(Space(1)).Padding(0, 0, Space(3)).Children(under)
		}
	})
}

func Stepper(c *ui.Context, v *float64, lo, hi, by float64, label, less, more string) ui.Element {
	p := Colors(c)
	const h, in = trackHeight, trackInset
	set := func(n float64) { *v = min(max(n, lo), hi) }
	up := func() { set(math.Floor(*v/by)*by + by) }
	down := func() { set(math.Ceil(*v/by)*by - by) }
	row := ui.Row(c).Height(h).Padding(in).Gap(Space(1)).Radius(RadiusField).Background(p.Fill).AlignItems(ui.Center)
	text := ui.Local(row, "text", func() string { return strconv.Itoa(int(*v)) })
	return row.Children(func() {
		step := func(icon *ui.SVG, label string, move func(), off bool) {
			b := ui.ButtonBase(c).Size(h-2*in, h-2*in).Radius(RadiusInner).Label(label).Tooltip(label).Disabled(off).TextColor(p.Ink)
			switch {
			case off:
				b = b.TextColor(p.Faint)
			case b.Hovered():
				b = b.Background(p.SegOn).Cursor(ui.CursorPointer)
			}
			if b.Children(func() { ui.Icon(c, icon).FontSize(TextControl) }).Clicked() {
				move()
			}
		}
		step(assets.Minus, less, down, *v <= lo)
		field := ui.TextInputBase(c, text).Label(label).Width(Space(9)).Radius(RadiusInner).
			FontSize(TextControl).FontWeight(WeightBold).FontFeatures(Tabular).TextColor(p.Ink).TextAlign(ui.Center)
		if field.Focused() {
			field.Background(p.Paper)
		}
		if n, err := strconv.Atoi(strings.TrimSpace(*text)); field.Changed() && err == nil && float64(n) >= lo && float64(n) <= hi {
			*v = float64(n)
		}
		raised, lowered := field.Shortcut(0, ui.KeyUp), field.Shortcut(0, ui.KeyDown)
		if raised {
			up()
		}
		if lowered {
			down()
		}
		step(assets.Plus, more, up, *v >= hi)
		if !field.Focused() || raised || lowered {
			*text = strconv.Itoa(int(*v))
		}
	})
}
