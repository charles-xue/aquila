package shared

import (
	"strings"
	"testing"
	"unicode/utf8"

	"github.com/egoist/mygo/ui"
	"github.com/egoist/mygo/ui/markdown"
	"github.com/egoist/mygo/ui/markdown/parser"
)

func TestLines(t *testing.T) {
	text := strings.Join([]string{"艾露娜：走吧。", "克劳德：嗯。", "", "## 差异", "- 只有 **Markdown** 版", "", "```", "a", "b", "```", "完"}, "\n")
	for i := range len(text) {
		if !strings.HasPrefix(lines(text), lines(text[:i])) && utf8.RuneStart(text[i]) {
			t.Fatalf("%q is not a piece of %q", lines(text[:i]), lines(text))
		}
	}
	o := markdown.Options{Extensions: parser.GFM}
	tt := ui.NewTester(func(c *ui.Context) { markdown.View(c, lines(text), &o) }, 400, 600)
	tt.Frame()
	got := strings.Join(tt.Texts(), "|")
	for _, want := range []string{"艾露娜：走吧。\n克劳德：嗯。", "差异", "Markdown", "a\nb", "完"} {
		if !strings.Contains(got, want) {
			t.Errorf("no %q in %q", want, tt.Texts())
		}
	}
	if strings.Contains(got, "**") || strings.Contains(got, "##") || strings.Contains(got, "a  ") {
		t.Errorf("as written: %q", tt.Texts())
	}
}
