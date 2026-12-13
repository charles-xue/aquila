package guide

import (
	"strings"

	"github.com/egoist/mygo/ui"
	"github.com/egoist/mygo/ui/markdown"

	"tomoru/internal/core"
	"tomoru/internal/ui/assets"
	"tomoru/internal/ui/kit"
	"tomoru/internal/ui/shared"
	"tomoru/locales"
)

type wikiEntry struct{ Name, Text string }

var wikiEntries = map[string]wikiEntry{
	"zh": {"星之碎片", "艾露娜在塔顶找到的发光石头。入夜后会发出蓝光，传说能实现持有者的一个愿望，但每实现一次，就会有一颗星星从夜空中消失。"},
	"ja": {"星の欠片", "エルナが塔の頂上で見つけた光る石。夜になると青く輝き、持ち主の願いをひとつ叶えると言われている。ただし願いが叶うたびに、夜空から星がひとつ消える。"},
	"en": {"Star Fragment", "The glowing stone Erna found on top of the tower. It shines blue at night and is said to grant its holder one wish, but each wish takes one star out of the night sky."},
	"ko": {"별의 조각", "에르나가 탑 꼭대기에서 찾은 빛나는 돌. 밤이 되면 푸르게 빛나며, 가진 사람의 소원을 하나 들어준다고 한다. 다만 소원이 이루어질 때마다 밤하늘에서 별 하나가 사라진다."},
}

func (g *Guide) wikiEntry() wikiEntry {
	if e, ok := wikiEntries[g.core.Preferences().Src]; ok {
		return e
	}
	return wikiEntries["en"]
}

type selectionTry struct {
	text     string
	x, y     float32
	picked   bool
	taken    bool
	overPick bool
	asked    bool
	md       markdown.Options
}

func (g *Guide) selectionOn() bool { return g.core.Preferences().SelectionTranslate }

func (g *Guide) leaveSelection() {
	if g.Step != stepSelection && g.selTry.asked {
		g.selTry = selectionTry{}
		g.core.CloseLookup()
	}
}

func (g *Guide) selection(c *ui.Context) {
	k := g.core
	on := g.selectionOn()
	if on {
		k.CheckSelectionAccess()
		c.After(core.RefreshEvery)
	}
	g.part(c, 0, func() {
		title(c, locales.SelectionTitle())
		body(c, locales.GuideSelectionIntro())
	})
	g.part(c, 1, func() {
		if !on {
			if kit.Button(c, kit.Primary, kit.Small, assets.Languages, locales.GuideSelectionTurnOn()).AlignSelf(ui.Start).Clicked() {
				k.SetSelectionTranslate(true)
				if core.AsksAccess() {
					g.nav.GuideAccessibility()
				}
			}
			note(c, locales.GuideSelectionLater())
			return
		}
		access := k.SelectionAccess
		denied := core.AsksAccess() && (access == core.PermissionDenied || access == core.PermissionUnknown)
		refused := !core.AsksAccess() && access == core.PermissionDenied
		setUp := !core.AsksAccess() && access == core.PermissionUnknown
		detail := locales.GuideSelectionTry()
		switch {
		case denied:
			detail = locales.SelectionAccessOff()
		case refused:
			detail = locales.SelectionDesktopNo()
		case setUp:
			detail = locales.SelectionExtension()
		case access == core.PermissionRelogin:
			detail = locales.ExtensionRelogin()
		}
		check(c, access == core.PermissionGranted, access == core.PermissionUnchecked, refused, locales.GuideSelectionOn(), detail)
		if denied && kit.Button(c, kit.Plain, kit.Small, nil, locales.OpenSystemSettings()).AlignSelf(ui.Start).Margin(0, 0, 0, kit.Space(7)).Clicked() {
			g.nav.GuideAccessibility()
		}
		if setUp && kit.Button(c, kit.Plain, kit.Small, nil, locales.ExtensionInstall()).AlignSelf(ui.Start).Margin(0, 0, 0, kit.Space(7)).Clicked() {
			k.RequestSelectionAccess()
		}
	})
}

const sampleWidth = 340

func (g *Guide) selectionStage(c *ui.Context) {
	k := g.core
	pal := kit.Colors(c)
	t := &g.selTry
	entry := g.wikiEntry()
	ui.Column(c).Fill().AlignItems(ui.Center).Justify(ui.Center).Gap(kit.Space(3)).Padding(kit.Space(6)).Children(func() {
		if !t.asked {
			onStage(c, locales.GuideSelectionHere(), kit.TextControl, .9).FontWeight(kit.WeightBold).
				Background(pal.Glass).Radius(kit.Pill(28)).Padding(kit.Space(2), kit.Space(4))
		}
		ui.Box(c).Width(sampleWidth).Children(func() {
			sample := glass(c, ui.Column(c).Selectable().Gap(kit.Space(2)).Padding(kit.Space(4), kit.Space(5))).Children(func() {
				ui.Text(c, entry.Name).FontSize(kit.TextBody).FontWeight(kit.WeightBold).TextColor(pal.SubTgt)
				ui.Text(c, entry.Text).FontSize(kit.TextBody).TextColor(pal.Starlight).LineHeight(1.5)
			})
			x, y, _ := sample.PointerPosition()
			if selected := joined(sample.SelectedTexts()); selected != t.text && !(selected == "" && t.overPick) {
				t.text, t.x, t.y, t.picked, t.taken = selected, x, y, false, false
			}
			if t.text != "" && !t.picked && !t.taken && !sample.Selecting() {
				t.picked = true
			}
			if !t.picked {
				t.overPick = false
				return
			}
			ui.Box(c).Absolute().Left(min(t.x+kit.Space(2), sampleWidth)).Top(t.y + kit.Space(2)).Children(func() {
				b := kit.PickButton(c, assets.Languages, locales.SelectionButton())
				t.overPick = b.Hovered()
				if b.Clicked() {
					t.picked, t.taken, t.asked, t.overPick = false, true, true, false
					k.LookUpText(t.text)
				}
			})
		})
		if !t.asked || !k.Lookup.Open() {
			return
		}
		ui.Column(c.Key("translated")).Width(sampleWidth).MaxHeight(220).Gap(kit.Space(2)).Padding(kit.Space(3), kit.Space(4)).
			Radius(kit.RadiusField).Background(pal.Paper).Shadow(0, 8, 24, 0, pal.Shade.Alpha(.3)).Clip().
			Transition(ui.ElementTransition{Animation: &kit.Resize, Size: true, Enter: &ui.Motion{Collapse: true}}).Children(func() {
			ui.Row(c).Gap(kit.Space(2)).AlignItems(ui.Center).Children(func() {
				ui.Icon(c, assets.Languages).FontSize(kit.IconSizeSmall).TextColor(pal.LanternText)
				ui.Text(c, locales.SelectionTitle()).FontSize(kit.TextCaption).FontWeight(kit.WeightBold).TextColor(pal.Ink)
			})
			shared.LookupResult(c, k, &t.md)
		})
	})
}

func joined(parts []ui.SelectedText) string {
	var b strings.Builder
	for _, p := range parts {
		r := []rune(p.Text)
		if p.Start >= p.End || p.End > len(r) {
			continue
		}
		if b.Len() > 0 {
			b.WriteByte('\n')
		}
		b.WriteString(string(r[p.Start:p.End]))
	}
	return strings.TrimSpace(b.String())
}
