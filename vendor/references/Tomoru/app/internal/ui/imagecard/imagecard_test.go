package imagecard

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"image"
	"image/png"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/egoist/mygo/ui"

	"tomoru/internal/core"
	"tomoru/internal/core/coretest"
	"tomoru/internal/translate"
	"tomoru/internal/ui/shared"
	"tomoru/locales"
)

func TestCard(t *testing.T) {
	k := coretest.NewWith(func(d *core.Deps) {
		d.ImageEndpoint = &translate.Endpoint{URL: "http://127.0.0.1:1", Model: "m", Format: translate.Index}
		d.Select = func(context.Context) ([]byte, image.Rectangle, error) {
			return nil, image.Rectangle{}, context.Canceled
		}
	})
	closed, picked := false, 0
	d := New(k, func() { closed = true }, func() { picked++ })
	tt := ui.NewTester(d.View, Width, Height)

	k.Screen = "unknown"
	tt.Frame()
	if !tt.HasText(locales.ScreenSelectWhy()) || tt.HasText(locales.TranslateInto()) {
		t.Errorf("no picture: %q", tt.Texts())
	}
	if err := tt.Click(locales.ScreenSelectTurnOn()); err != nil || !k.ScreenAsking {
		t.Errorf("turn on: %v, asking %v", err, k.ScreenAsking)
	}
	k.ScreenAsking, k.Screen = false, "denied"
	tt.Frame()
	if !tt.HasText(locales.GuideSelectSettings()) || !tt.HasText(locales.OpenSystemSettings()) {
		t.Errorf("to System Settings: %q", tt.Texts())
	}
	k.Screen = "granted"
	tt.Frame()
	if err := tt.Click(locales.TranslateScreen()); err != nil || picked != 1 {
		t.Errorf("select: %v, picked %d", err, picked)
	}

	var b bytes.Buffer
	png.Encode(&b, image.NewRGBA(image.Rect(0, 0, 600, 120)))
	k.Image = core.ImageView{PNG: b.Bytes(), Running: true}
	tt.Frame()
	if !tt.HasText(locales.ImageTranslating()) || !tt.HasText(locales.ImageNote()) {
		t.Errorf("translating: %q", tt.Texts())
	}
	k.Image.Text = "艾露娜：克劳德。"
	tt.Frame()
	tt.Advance(16 * time.Millisecond)
	tt.Frame()
	if texts := strings.Join(tt.Texts(), ""); tt.HasText("艾露娜：克劳德。") || !strings.Contains(texts, "艾") {
		t.Errorf("streaming: %q", tt.Texts())
	}
	k.Image.Running = false
	tt.Advance(time.Second)
	tt.Frame()
	if !tt.HasText("艾露娜：克劳德。") {
		t.Errorf("translated: %q", tt.Texts())
	}
	if err := tt.Click(locales.Copy()); err != nil {
		t.Fatal(err)
	}
	if tt.Clipboard() != "艾露娜：克劳德。" || !tt.HasText(locales.Copied()) {
		t.Errorf("copied %q, %q", tt.Clipboard(), tt.Texts())
	}
	tt.Advance(2 * time.Second)
	tt.Frame()
	if !tt.HasText(locales.Copy()) {
		t.Errorf("still copied: %q", tt.Texts())
	}

	if !tt.HasText(shared.LangName("zh")) {
		t.Errorf("into %q: %q", k.ImageTgt(), tt.Texts())
	}
	if err := tt.Click(locales.TranslateInto()); err != nil {
		t.Fatal(err)
	}
	if err := tt.ChooseMenuItem(shared.LangName("en")); err != nil {
		t.Fatalf("%v: %q", err, tt.Menu())
	}
	tt.Frame()
	if k.ImageTgt() != "en" || k.Prefs.Tgt != "zh" || !k.Image.Running || !tt.HasText(shared.LangName("en")) {
		t.Errorf("into English: %q, subtitles %q, %+v", k.ImageTgt(), k.Prefs.Tgt, k.Image)
	}

	var long []string
	for i := range 40 {
		long = append(long, fmt.Sprintf("第%d句", i+1))
	}
	k.Image.Text, k.Image.Running = strings.Join(long, "\n\n"), true
	for range 60 {
		tt.Advance(50 * time.Millisecond)
		tt.Frame()
	}
	last, ok := tt.Find("第40句")
	copyButton, _ := tt.Find(locales.Copy())
	if !ok || last.Y+last.H > copyButton.Y || copyButton.Y+copyButton.H > Height {
		t.Errorf("the end %v, Copy %v, in a card %d tall", last, copyButton, Height)
	}
	k.Image.Running = false

	k.Image = core.ImageView{PNG: b.Bytes(), Err: errors.New("503 Service Unavailable")}
	tt.Frame()
	if !tt.HasText(locales.ImageFailed()) || !tt.HasText("503 Service Unavailable") || !tt.HasText(locales.Retry()) {
		t.Errorf("failed: %q", tt.Texts())
	}
	late := &url.Error{Op: "Post", URL: translate.CloudURL, Err: context.DeadlineExceeded}
	k.Image = core.ImageView{PNG: b.Bytes(), Via: "cloud", Err: late}
	tt.Frame()
	if !tt.HasText(locales.TranslationFailedCloud()) || tt.HasText(late.Error()) {
		t.Errorf("no answer: %q", tt.Texts())
	}
	k.Image = core.ImageView{PNG: b.Bytes(), Via: "cloud", Err: translate.ErrStalled}
	tt.Frame()
	if !tt.HasText(locales.TranslationFailedCloud()) {
		t.Errorf("no words: %q", tt.Texts())
	}

	if err := tt.Click(locales.Close()); err != nil || !closed {
		t.Errorf("close: %v, closed %v", err, closed)
	}
}

func TestFit(t *testing.T) {
	strip := FitHeight(Width, 1200, 120)
	if strip >= Height || strip < MinHeight {
		t.Errorf("a strip: %d tall", strip)
	}
	if tall := FitHeight(Width, 800, 1200); tall <= strip || tall > Height {
		t.Errorf("a page: %d tall, a strip %d", tall, strip)
	}

	k := coretest.NewWith(func(d *core.Deps) {
		d.ImageEndpoint = &translate.Endpoint{URL: "http://127.0.0.1:1", Model: "m", Format: translate.Index}
	})
	d := New(k, func() {}, func() {})
	peeked := 0
	d.Peek = func() { peeked++ }
	var b bytes.Buffer
	png.Encode(&b, image.NewRGBA(image.Rect(0, 0, 1200, 120)))
	k.Image = core.ImageView{PNG: b.Bytes(), Running: true}
	tt := ui.NewTester(d.View, Width, strip)
	tt.Frame()
	waiting, _ := tt.Find(locales.ImageTranslating())
	copyButton, ok := tt.Find(locales.Copy())
	if !ok || copyButton.Y+copyButton.H > float32(strip) || copyButton.Y-(waiting.Y+waiting.H) < fitLines*lineHeight {
		t.Errorf("waiting at %v, Copy %v, in a card %d tall", waiting, copyButton, strip)
	}

	if err := tt.Click(locales.ImageZoomIn()); err != nil || peeked != 1 {
		t.Errorf("whole: %v, peeked %d", err, peeked)
	}
}
