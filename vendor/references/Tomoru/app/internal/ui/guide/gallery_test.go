package guide

import (
	"fmt"
	"image"
	"image/draw"
	"image/png"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/egoist/mygo/i18n"
	"github.com/egoist/mygo/ui"

	"tomoru/internal/core"
	"tomoru/internal/core/coretest"
	"tomoru/internal/live"
)

func TestGallery(t *testing.T) {
	dir := coretest.GalleryDir(t)
	if dir == "" {
		t.Skip("TOMORU_GALLERY is not set")
	}
	for _, dark := range []bool{false, true} {
		sheet := image.NewRGBA(image.Rect(0, 0, ContentWidth*2, ContentHeight*2*steps))
		for step := range steps {
			k := coretest.New()
			if !strings.HasPrefix(i18n.Locale(), "zh") {
				k.Prefs.Tgt = "en"
			}
			k.Access = "granted"
			k.Screen = "unknown"
			switch step {
			case stepTry:
				k.Err, k.Running = nil, true
				k.State = live.State{Phase: live.PhaseListening, Voice: true}
			case stepPicture:
				k.Image = core.ImageView{PNG: []byte{0}, Text: "艾露娜\n克劳德，塔顶上那个发光的东西……该不会就是「星之碎片」吧？"}
			case stepSelection:
				k.Prefs.SelectionTranslate, k.SelectionAccess = true, core.PermissionGranted
				k.Lookup = core.LookupView{Src: "星の欠片", Text: "**星之碎片**：艾露娜在塔顶找到的发光石头。"}
			}
			g := New(k, &coretest.Nav{})
			g.Step, g.pendingStep = step, step
			g.selTry.asked = step == stepSelection
			tt := ui.NewTester(g.View, ContentWidth, ContentHeight)
			tt.SetScale(2)
			tt.SetDark(dark)
			tt.Advance(2 * time.Second)
			tt.Frame()
			at := image.Pt(0, step*ContentHeight*2)
			draw.Draw(sheet, image.Rectangle{Min: at, Max: at.Add(tt.Image().Bounds().Size())}, tt.Image(), image.Point{}, draw.Src)
		}
		f, err := os.Create(filepath.Join(dir, fmt.Sprintf("guide-%s.png", map[bool]string{false: "light", true: "dark"}[dark])))
		if err != nil {
			t.Fatal(err)
		}
		if err := png.Encode(f, sheet); err != nil {
			t.Fatal(err)
		}
		f.Close()
	}
}
