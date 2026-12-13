package settings

import (
	"github.com/egoist/mygo/ui"

	"tomoru/internal/core"
	"tomoru/internal/models"
	"tomoru/internal/ui/assets"
	"tomoru/internal/ui/kit"
	"tomoru/internal/ui/shared"
	"tomoru/locales"
)

func (s *Settings) speakersCard(c *ui.Context) {
	k := s.core
	if !models.Diarized() || k.ModelsDir() == "" {
		return
	}
	p := kit.Colors(c)
	st := k.ModelStatus(models.DiarizerID)
	apple := k.InUse(core.ASR) == "apple"
	ink, muted := p.Ink, p.InkMuted
	if apple {
		ink, muted = p.Faint, p.Faint
	}
	kit.Card(c).Children(func() {
		ui.Row(c).Gap(kit.Space(3)).AlignItems(ui.Center).Children(func() {
			ui.Column(c).Grow(1).MinWidth(0).Gap(kit.Space(1)).Children(func() {
				ui.Row(c).Gap(kit.Space(1)).AlignItems(ui.Center).Children(func() {
					ui.Text(c, locales.Speakers()).FontSize(kit.TextBody).TextColor(ink).MaxLines(1)
					if apple {
						ui.Icon(c, assets.Info).FontSize(kit.TextCaption).TextColor(p.Faint).Tooltip(locales.SpeakersApple())
					}
				})
				ui.Text(c, locales.SpeakersDesc()).FontSize(kit.TextCaption).TextColor(muted).MaxLines(2)
				switch {
				case apple:
				case st.State == models.Missing:
					ui.Text(c, locales.SpeakersNeedModel(shared.Size(st.Total))).FontSize(kit.TextCaption).TextColor(muted)
					if st.Err != nil {
						kit.Warning(c, shared.DownloadError(st.Err)).MaxLines(2)
					}
				case k.Preferences().Speakers && k.SpeakersFailed() != nil:
					kit.Warning(c, locales.SpeakersFailed(k.SpeakersFailed().Error())).MaxLines(2)
				}
				if k.NoGPU() {
					ui.Text(c, locales.SpeakersNoGPU()).FontSize(kit.TextCaption).TextColor(muted).MaxLines(2)
				}
			})
			s.speakersControl(c, st, apple)
		})
		if st.State == models.Downloading {
			c.After(progressRedraw)
			kit.OptionProgress(c, float64(st.Done)/float64(max(st.Total, 1)), locales.Downloading(shared.Size(st.Done), shared.Size(st.Total)))
		}
	})
}

func (s *Settings) speakersControl(c *ui.Context, st models.Status, apple bool) {
	k := s.core
	off := k.Preferences().Speakers
	if apple {
		off = false
		kit.Switch(c, &off, locales.Speakers()).Disabled(true)
		return
	}
	switch st.State {
	case models.Downloading:
		if kit.CancelButton(c, locales.Cancel()).Clicked() {
			k.CancelDownload(models.DiarizerID)
		}
	case models.Verifying:
		kit.Caption(c, locales.Verifying())
	case models.Ready:
		if kit.Switch(c, &off, locales.Speakers()).Changed() {
			k.SetSpeakers(off)
		}
	default:
		label := locales.DownloadModel()
		switch {
		case st.Done > 0:
			label = locales.DownloadResume()
		case st.Err != nil:
			label = locales.Retry()
		}
		if kit.Button(c, kit.Primary, kit.Small, assets.Download, label).Clicked() {
			k.SetSpeakers(true)
			k.Download(models.DiarizerID)
		}
	}
}
