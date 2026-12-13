package settings

import (
	"github.com/egoist/mygo"
	"github.com/egoist/mygo/i18n"
	"github.com/egoist/mygo/plugins/updater"
	"github.com/egoist/mygo/ui"

	"tomoru/internal/core"
	"tomoru/internal/prefs"
	"tomoru/internal/ui/assets"
	"tomoru/internal/ui/kit"
	"tomoru/internal/ui/shared"
	"tomoru/locales"
)

func (s *Settings) about(c *ui.Context) {
	p := kit.Colors(c)
	site := core.SitePage(shownLanguage())
	ui.Row(c).Gap(kit.Space(5)).AlignItems(ui.Center).Children(func() {
		ui.Image(c, assets.AppIcon).Size(104, 104).Margin(-8)
		ui.Column(c).Gap(kit.Space(1)).Grow(1).Children(func() {
			ui.Link(c, "Tomoru", site).FontSize(kit.TextDisplay).FontWeight(kit.WeightHeavy).TextColor(p.Ink).AlignSelf(ui.Start)
			ui.Text(c, locales.Tagline()).FontSize(kit.TextBody).TextColor(p.InkMuted)
		})
		ui.Row(c).Gap(kit.Space(2)).Children(func() {
			if kit.Button(c, kit.Plain, kit.Small, assets.Globe, locales.AboutWebsite()).Clicked() {
				c.OpenURL(site)
			}
			if kit.Button(c, kit.Plain, kit.Small, assets.GitHub, "GitHub").Clicked() {
				c.OpenURL(core.Repo)
			}
		})
	})
	kit.RowsCard(c).Children(func() {
		kit.SettingRow(c, 0, locales.AboutVersion(mygo.App.Version()), "", func() {
			if kit.Button(c, kit.Plain, kit.Small, nil, locales.CheckForUpdates()).Clicked() {
				updater.CheckForUpdates()
			}
		})
		kit.SettingRow(c, 1, locales.AboutGuide(), "", func() {
			if kit.Button(c, kit.Plain, kit.Small, nil, locales.AboutRerun()).Clicked() {
				s.core.UpdatePrefs(func(p *prefs.Prefs) { p.Onboarded, p.GuidePage = false, "" })
				s.nav.ShowGuide()
			}
		})
		if path := s.core.LogPath(); path != "" {
			kit.SettingRow(c, 2, locales.AboutLogs(), "", func() {
				if kit.Button(c, kit.Plain, kit.Small, nil, shared.OnEach(locales.ShowInFinder(), locales.ShowInExplorer(), locales.ShowInFolder())).Clicked() {
					mygo.Shell.ShowItemInFolder(path)
				}
			})
		}
		kit.SettingRow(c, 3, locales.Feedback(), locales.FeedbackHint(), func() {
			if kit.Button(c, kit.Plain, kit.Small, nil, locales.FeedbackOpen()).Clicked() {
				s.feedback.open = true
			}
		})
	})
	s.feedbackDialog(c)
	kit.Card(c).Children(func() {
		ui.Row(c).Gap(kit.Space(3)).AlignItems(ui.Center).Children(func() {
			kit.Linked(c, locales.AboutLicense(), "GPL-3.0", core.Repo+"/blob/main/LICENSE", kit.TextBody, p.Ink).
				FontWeight(kit.WeightMedium).Grow(1)
			if dir := s.core.LicensesDir(); dir != "" {
				if kit.Button(c, kit.Plain, kit.Small, nil, locales.AboutLicenses()).Clicked() {
					mygo.Shell.OpenPath(dir)
				}
			}
		})
		ui.Grid(c).ColumnTracks(ui.FitContent(), ui.Fr(1), ui.Fr(1), ui.FitContent()).Children(func() {
			for i, w := range credits() {
				cell := func(body func()) ui.Element {
					e := ui.Row(c).AlignItems(ui.Center).Padding(kit.Space(2), kit.Space(6), kit.Space(2), 0)
					if i > 0 {
						e = e.BorderWidth(1, 0, 0).BorderColor(p.Line)
					}
					return e.Children(body)
				}
				text := func(s string) func() {
					return func() { ui.Text(c, s).FontSize(kit.TextBody).TextColor(p.InkMuted) }
				}
				cell(text(w.role))
				cell(func() {
					ui.Row(c).Gap(kit.Space(1)).AlignItems(ui.Center).Children(func() {
						ui.Link(c, w.name, w.url).FontSize(kit.TextBody).FontWeight(kit.WeightMedium).TextColor(p.Ink)
						ui.Icon(c, assets.Opens).FontSize(kit.TextCaption).TextColor(p.InkMuted).Cursor(ui.CursorPointer).OnClick(func() { c.OpenURL(w.url) })
					})
				})
				cell(func() {
					ui.Link(c, w.owner, "https://github.com/"+w.owner).FontSize(kit.TextBody).TextColor(p.InkMuted)
				})
				cell(text(w.license)).Padding(kit.Space(2), 0).Justify(ui.End)
			}
		})
	})
}

func shownLanguage() string {
	_, lang, _ := locales.Catalog.Message(i18n.Locale(), "tagline")
	return lang
}

type credit struct{ role, name, url, owner, license string }

func credits() []credit {
	return []credit{
		{locales.CreditTranslation(), "Index-Translate", core.CloudRepo, "bilibili", "Apache-2.0"},
		{locales.CreditLocalModels(), "llama.cpp", "https://github.com/ggml-org/llama.cpp", "ggml-org", "MIT"},
		{locales.CreditRecognition(), "sherpa-onnx", "https://github.com/k2-fsa/sherpa-onnx", "k2-fsa", "Apache-2.0"},
		{locales.CreditVoice(), "Silero VAD", "https://github.com/snakers4/silero-vad", "snakers4", "MIT"},
		{locales.CreditUI(), "MyGo", "https://github.com/egoist/mygo", "egoist", "MIT"},
		{locales.CreditIcons(), "Lucide", "https://github.com/lucide-icons/lucide", "lucide-icons", "ISC"},
	}
}
