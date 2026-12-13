package guide

import (
	"github.com/egoist/mygo/ui"

	"tomoru/internal/core"
	"tomoru/internal/ui/assets"
	"tomoru/internal/ui/kit"
	"tomoru/internal/ui/subtitle"
	"tomoru/locales"
)

func (g *Guide) extension(c *ui.Context) {
	k := g.core
	k.CheckPointerAccess()
	c.After(core.RefreshEvery)
	access := k.PointerAccess
	g.part(c, 0, func() {
		title(c, locales.GuideExtensionTitle())
		body(c, locales.GuideExtensionIntro())
	})
	g.part(c, 1, func() {
		ui.Column(c).Gap(kit.Space(3)).Margin(6, 0, 0, 0).Children(func() {
			permissionRow(c, assets.Lock, locales.ExtensionName(), locales.ExtensionWhat(), func() {
				mark(c, 22, access == core.PermissionGranted || access == core.PermissionRelogin,
					access == core.PermissionUnchecked, access == core.PermissionDenied)
			})
		})
	})
	text := ""
	switch access {
	case core.PermissionRelogin:
		text = locales.ExtensionRelogin()
	case core.PermissionDenied:
		text = locales.ExtensionDenied()
	}
	if text != "" {
		g.part(c, 2, func() { note(c.Key(text), text).Transition(kit.Rise(0)) })
	}
}

func (g *Guide) extensionStage(c *ui.Context) {
	p := g.core.Preferences()
	samples := subtitle.Samples(p)
	ui.Column(c).Fill().AlignItems(ui.Center).Justify(ui.Center).Gap(kit.Space(3)).Padding(kit.Space(6)).Children(func() {
		glass(c, ui.Row(c).Size(36, 36).Radius(kit.Pill(36)).Center()).Children(func() {
			ui.Icon(c, assets.Lock).FontSize(kit.IconSizeSmall).TextColor(kit.Colors(c).Starlight.Alpha(.85))
		})
		ui.Column(c).Width(340).Gap(kit.Space(2)).Children(func() {
			subtitle.Draw(c, samples[max(0, len(samples)-1):], p, .62, 340, subtitle.NoBlock)
		})
	})
}
