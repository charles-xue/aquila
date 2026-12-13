package settings

import (
	"slices"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/i18n"
	"github.com/egoist/mygo/ui"

	"tomoru/internal/core"
	"tomoru/internal/prefs"
	"tomoru/internal/proxy"
	"tomoru/internal/ui/kit"
	"tomoru/internal/ui/shared"
	"tomoru/locales"
)

func (s *Settings) general(c *ui.Context) {
	k := s.core
	before := k.Preferences()
	draft := before.Clone()
	defer func() { k.ApplyPreferences(before, draft) }()
	p := kit.Colors(c)
	ui.Text(c, locales.TabGeneral()).FontSize(kit.TextDisplay).FontWeight(kit.WeightHeavy).TextColor(p.Ink)
	basis := kit.ControlCardWidth(c, locales.Appearance(), locales.UiLanguage(), locales.Shortcut(), locales.ImageShortcut())
	kit.Groups(c, func() {
		kit.Group(c, locales.PrefsLook(), nil, kit.RowsCard, func() {
			kit.SettingRow(c, 0, locales.Appearance(), "", func() {
				at := max(0, slices.Index(prefs.Appearances, draft.Appearance))
				if kit.Segmented(c, &at, locales.AppearanceSystem(), locales.AppearanceLight(), locales.AppearanceDark()).Label(locales.Appearance()).Changed() {
					draft.Appearance = prefs.Appearances[at]
					s.nav.SetAppearance(draft.Appearance)
				}
			})
			kit.SettingRow(c, 1, locales.UiLanguage(), "", func() { s.uiLanguage(c) })
		}).Grow(1).Basis(basis)
		kit.Group(c, locales.PrefsStart(), nil, kit.RowsCard, func() {
			label := locales.AutoStart()
			if !draft.Translates() {
				label = locales.AutoStartSubtitles()
			}
			kit.SettingRow(c, 0, label, "", func() { kit.Switch(c, &draft.AutoStart, label) })
			kit.SettingRow(c, 1, locales.PauseAfterLabel(), "", func() {
				pause := !draft.KeepRunning
				if kit.Switch(c, &pause, locales.PauseAfterLabel()).Changed() {
					draft.KeepRunning = !pause
				}
			})
			i := 2
			if !draft.KeepRunning {
				kit.SettingRow(c, i, locales.PauseWait(), "", func() {
					kit.Stepper(c, &draft.PauseAfterMinutes, prefs.MinPauseAfter, prefs.MaxPauseAfter, 5, locales.PauseWait(), locales.PauseWaitLess(), locales.PauseWaitMore())
				})
				i++
			}
			kit.SettingRow(c, i, locales.OpenAtLogin(), k.LoginErr, func() {
				login := k.AtLogin
				if kit.Switch(c, &login, locales.OpenAtLogin()).Changed() {
					k.SetOpenAtLogin(login)
				}
			})
			kit.SettingRow(c, i+1, locales.Shortcut(), "", func() {
				kit.Control(c, func() { shared.ShortcutField(c, k, s.nav, core.StartStop, locales.Shortcut(), &s.startStopKeys) })
			})
			kit.SettingRow(c, i+2, locales.ImageShortcut(), "", func() {
				kit.Control(c, func() { shared.ShortcutField(c, k, s.nav, core.PictureShortcut, locales.ImageShortcut(), &s.imageKeys) })
			})
		}).Grow(1).Basis(basis)
		s.network(c, &draft)
	})
}

func (s *Settings) network(c *ui.Context, draft *prefs.Prefs) {
	k := s.core
	k.RefreshSystemProxy()
	c.After(core.RefreshEvery)
	kit.Group(c, locales.PrefsNetwork(), nil, kit.RowsCard, func() {
		kit.SettingRow(c, 0, locales.UseProxy(), locales.UseProxyDesc(), func() {
			on := !draft.NoProxy
			if kit.Switch(c, &on, locales.UseProxy()).Changed() {
				draft.NoProxy = !on
			}
		})
		if draft.NoProxy {
			return
		}
		desc, placeholder := locales.ProxySystemNone(), "127.0.0.1:7890"
		if k.SystemProxy != "" {
			desc, placeholder = locales.ProxySystem(k.SystemProxy), k.SystemProxy
		}
		if _, err := proxy.Parse(draft.ProxyURL); err != nil {
			desc = locales.ProxyInvalid()
		}
		kit.SettingRow(c, 1, locales.ProxyAddress(), desc, func() {
			kit.TextField(c, &draft.ProxyURL).Placeholder(placeholder).Width(kit.Space(52)).Label(locales.ProxyAddress())
		})
	}).Grow(1).Basis(360)
}

func (s *Settings) uiLanguage(c *ui.Context) {
	p := s.core.Preferences()
	options := append([]string{""}, mygo.App.Languages()...)
	name := func(tag string) string {
		if tag == "" {
			return locales.UiLanguageSystem()
		}
		return i18n.Autonym(tag)
	}
	kit.Picker(c, name(p.UILang), kit.Choices(p.UILang, [][]string{options}, name, func(tag string) {
		s.core.UpdatePrefs(func(p *prefs.Prefs) { p.UILang = tag })
		mygo.App.SetLocale(tag)
	})).Label(locales.UiLanguage())
}
