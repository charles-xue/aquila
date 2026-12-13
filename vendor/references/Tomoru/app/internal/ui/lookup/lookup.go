package lookup

import (
	"math"
	"time"

	"github.com/egoist/mygo/ui"
	"github.com/egoist/mygo/ui/markdown"

	"tomoru/internal/core"
	"tomoru/internal/ui/assets"
	"tomoru/internal/ui/kit"
	"tomoru/internal/ui/shared"
	"tomoru/locales"
)

const Width, Height = 400, 300

type Window struct {
	core   *core.Core
	close  func()
	copied time.Time
	md     markdown.Options
	scroll ui.ScrollState
}

func New(k *core.Core, close func()) *Window {
	return &Window{core: k, close: close}
}

func (d *Window) View(c *ui.Context) {
	kit.Paper(c)
	c.OnWindowShortcut(0, ui.KeyEscape, d.close)
	p := kit.Colors(c)
	c.Root().Background(p.Paper)
	ui.Column(c).Fill().Padding(0, kit.Space(4), kit.Space(4)).Gap(kit.Space(3)).Children(func() {
		d.head(c)
		if d.scroll.Y >= d.scroll.MaxY {
			d.scroll.Y = math.MaxFloat32
		}
		ui.Scroll(c).TrackScroll(&d.scroll).Grow(1).Basis(0).MinHeight(0).Children(func() {
			ui.Column(c).Gap(kit.Space(3)).Children(func() {
				d.source(c)
				d.translation(c)
			})
		})
		d.foot(c)
	})
}

func (d *Window) head(c *ui.Context) {
	k, p := d.core, kit.Colors(c)
	ui.Row(c).Gap(kit.Space(2)).Padding(kit.Space(4), 0, 0).AlignItems(ui.Center).DragWindow().Children(func() {
		ui.Icon(c, assets.Languages).FontSize(kit.IconSizeButton).TextColor(p.LanternText)
		ui.Text(c, locales.SelectionTitle()).FontSize(kit.TextBody).FontWeight(kit.WeightBold).TextColor(p.Ink).SingleLine()
		ui.Spacer(c)
		tgt := k.ImageTgt()
		kit.Picker(c, shared.LangName(tgt), kit.Choices(tgt, shared.LangChoices(k.TargetLangs()), shared.LangName, k.SetImageTgt)).
			Label(locales.TranslateInto())
		if kit.IconButton(c, kit.Close, kit.Small, assets.Close, locales.Close()).Clicked() {
			d.close()
		}
	})
}

func (d *Window) source(c *ui.Context) {
	p := kit.Colors(c)
	ui.Column(c).Selectable().Radius(kit.RadiusInner).Background(p.Sand).Padding(kit.Space(2), kit.Space(3)).Children(func() {
		ui.Text(c, d.core.Lookup.Src).FontSize(kit.TextCaption).TextColor(p.InkMuted)
	})
}

func (d *Window) translation(c *ui.Context) { shared.LookupResult(c, d.core, &d.md) }

func (d *Window) engine(c *ui.Context) {
	k := d.core
	name := func(id string) string {
		e, ok := k.Engine(core.MT, id)
		if !ok {
			e.ID = id
		}
		return shared.EngineName(e)
	}
	chosen := k.SelectionEngine()
	follows := chosen == ""
	auto := locales.SceneEngineDefault(name(k.Active(core.MT)))
	kit.Picker(c, name(k.Lookup.Via), func(m *ui.Menu) {
		if m.Item(auto).Checked(follows).Chosen() {
			k.SetSelectionEngine("")
		}
		m.Separator()
		for _, e := range k.UsableEngines(core.MT) {
			if m.Item(shared.EngineName(e)).Checked(!follows && e.ID == chosen).Chosen() {
				k.SetSelectionEngine(e.ID)
			}
		}
	}).Label(locales.SelectionEngine()).Shrink(1).MinWidth(0)
}

func (d *Window) foot(c *ui.Context) {
	k := d.core
	ui.Row(c).Gap(kit.Space(3)).AlignItems(ui.Center).Children(func() {
		d.engine(c)
		ui.Spacer(c)
		label, icon := locales.Copy(), assets.Copy
		if left := d.copied.Add(1500 * time.Millisecond).Sub(c.Now()); left > 0 {
			label, icon = locales.Copied(), assets.Check
			c.After(left)
		}
		if kit.Off(c, kit.Button(c, kit.Plain, kit.Small, icon, label), k.Lookup.Text == "" || k.Lookup.Running).Clicked() {
			c.Services().WriteClipboard(k.Lookup.Text)
			d.copied = c.Now()
		}
	})
}
