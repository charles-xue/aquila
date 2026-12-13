package shared

import (
	"errors"
	"strings"
	"time"

	"github.com/egoist/mygo/ui"
	"github.com/egoist/mygo/ui/markdown"
	"github.com/egoist/mygo/ui/markdown/parser"

	"tomoru/internal/core"
	"tomoru/internal/ui/assets"
	"tomoru/internal/ui/kit"
	"tomoru/locales"
)

func Translated(c *ui.Context, text string, running bool, ink ui.Color, md *markdown.Options) {
	md.Theme = &markdown.Theme{FontSize: kit.TextBody, Text: ink, LineHeight: 1.4}
	md.Extensions = parser.GFM
	md.Reveal = &markdown.Reveal{Unit: markdown.ByCharacter}
	md.ShareSelection = true
	ui.Column(c).Selectable().Children(func() {
		if src := lines(text); running {
			markdown.Stream(c, src, md)
		} else {
			markdown.View(c, src, md)
		}
	})
}

func Translating(c *ui.Context) {
	kit.Waiting(c, locales.ImageTranslating())
	ui.Column(c).Gap(kit.Space(3)).Padding(kit.Space(1), 0, 0).Children(func() {
		for i, w := range []float32{100, 86, 58} {
			bar := ui.Box(c.Key(i)).WidthPercent(w).Height(kit.TextCaption).Radius(kit.Pill(kit.TextCaption)).Background(kit.Colors(c).Sand)
			bar.Opacity(bar.Keyframes("breathe", []ui.Keyframe{
				{Value: .55},
				{At: 900 * time.Millisecond, Value: 1, Ease: ui.EaseInOut},
			}, ui.KeyframeOptions{Repeat: ui.RepeatForever, Alternate: true, Delay: time.Duration(i) * 150 * time.Millisecond}))
		}
	})
}

func lines(text string) string {
	var b strings.Builder
	code := false
	for line := range strings.SplitAfterSeq(text, "\n") {
		l, ended := strings.CutSuffix(line, "\n")
		switch t := strings.TrimLeft(l, " "); {
		case ended && len(l)-len(t) < 4 && (strings.HasPrefix(t, "```") || strings.HasPrefix(t, "~~~")):
			code = !code
		case ended && !code:
			line = l + "  \n"
		}
		b.WriteString(line)
	}
	return b.String()
}

func LookupResult(c *ui.Context, k *core.Core, md *markdown.Options) {
	l := k.Lookup
	switch {
	case l.Text != "":
		Translated(c, l.Text, l.Running, kit.Colors(c).Ink, md)
	case l.Running:
		Translating(c)
	}
	if l.Err == nil {
		return
	}
	ui.Row(c).Gap(kit.Space(3)).AlignItems(ui.Center).Children(func() {
		ui.Column(c).Grow(1).Gap(kit.Space(1)).Children(func() {
			kit.Warning(c, locales.LookupFailed())
			why := l.Err.Error()
			if errors.Is(l.Err, core.ErrModelMissing) || errors.Is(l.Err, core.ErrModelsMoving) || errors.Is(l.Err, core.ErrModelBusy) ||
				errors.Is(l.Err, core.ErrNoEndpoint) || errors.Is(l.Err, core.ErrMTCloudKey) || errors.As(l.Err, new(core.LocalError)) {
				why = ErrorText(l.Err)
			}
			kit.Caption(c, why).MaxLines(3)
		})
		if kit.Button(c, kit.Plain, kit.Small, assets.Reset, locales.Retry()).Clicked() {
			k.RetryLookup()
		}
	})
}
