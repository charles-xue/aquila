package lookup

import (
	"errors"
	"testing"
	"time"

	"github.com/egoist/mygo/ui"

	"tomoru/internal/core"
	"tomoru/internal/core/coretest"
	"tomoru/internal/ui/shared"
	"tomoru/locales"
)

func TestWindow(t *testing.T) {
	k := coretest.New()
	closed := 0
	d := New(k, func() { closed++ })
	tt := ui.NewTester(d.View, Width, Height)

	k.Lookup = core.LookupView{Src: "チャプター7のボス戦", Running: true, Via: "cloud"}
	tt.Frame()
	if !tt.HasText("チャプター7のボス戦") || !tt.HasText(locales.ImageTranslating()) || !tt.HasText(locales.SelectionTitle()) {
		t.Errorf("translating: %q", tt.Texts())
	}
	if err := tt.Click(locales.Copy()); err == nil && tt.Clipboard() != "" {
		t.Errorf("copied %q before the translation came", tt.Clipboard())
	}

	k.Lookup.Text, k.Lookup.Running = "第7章的 Boss 战", false
	tt.Frame()
	if !tt.HasText("第7章的 Boss 战") || tt.HasText(locales.ImageTranslating()) {
		t.Errorf("translated: %q", tt.Texts())
	}
	if err := tt.Click(locales.Copy()); err != nil {
		t.Fatal(err)
	}
	if tt.Clipboard() != "第7章的 Boss 战" || !tt.HasText(locales.Copied()) {
		t.Errorf("copied %q, %q", tt.Clipboard(), tt.Texts())
	}
	tt.Advance(2 * time.Second)
	tt.Frame()

	if !tt.HasText(shared.LangName(k.ImageTgt())) {
		t.Errorf("into %q: %q", k.ImageTgt(), tt.Texts())
	}
	scene, _ := k.Engine(core.MT, k.Active(core.MT))
	if !tt.HasText(shared.EngineName(scene)) {
		t.Errorf("no engine %q: %q", k.Active(core.MT), tt.Texts())
	}

	k.Lookup.Text, k.Lookup.Err = "", errors.New("translate: 500 Internal Server Error")
	tt.Frame()
	if !tt.HasText(locales.LookupFailed()) || !tt.HasText("translate: 500 Internal Server Error") || !tt.HasText(locales.Retry()) {
		t.Errorf("failed: %q", tt.Texts())
	}
	if err := tt.Click(locales.Retry()); err != nil || !k.Lookup.Running || k.Lookup.Err != nil {
		t.Errorf("retry: %v, %+v", err, k.Lookup)
	}

	tt.Key(0, ui.KeyEscape)
	tt.Frame()
	if err := tt.Click(locales.Close()); err != nil || closed != 2 {
		t.Errorf("closed %d times: %v", closed, err)
	}
}
