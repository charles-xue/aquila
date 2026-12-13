package main

import (
	"encoding/json"
	"fmt"
	"go/ast"
	"go/parser"
	"go/token"
	"os"
	"os/exec"
	"path"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"testing"
	"unicode"
)

var unpairedDocs = []string{"AGENTS.md", "CLAUDE.md", "app/CHANGELOG.md", ".claude/", ".github/", "third_party/licenses/"}

var mediaAllowed = []string{"app/internal/samples/audio/", "site/public/assets/"}

var mediaExtensions = []string{".wav", ".mp3", ".m4a", ".flac", ".ogg", ".opus", ".aac", ".mp4", ".mkv", ".webm", ".mov", ".avi"}

var secretPattern = regexp.MustCompile(`sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{30,}|xox[abpr]-[A-Za-z0-9-]{10,}`)

var unknownFields = []string{"extension", "extra"}

const readmeBudget = 15 << 10

func tracked(t *testing.T, patterns ...string) []string {
	t.Helper()
	out, err := exec.Command("git", append([]string{"-C", "..", "ls-files", "--cached", "--others", "--exclude-standard", "--"}, patterns...)...).Output()
	if err != nil {
		t.Fatalf("git ls-files: %v", err)
	}
	var files []string
	for _, f := range strings.Split(strings.TrimSpace(string(out)), "\n") {
		if f != "" {
			if _, err := os.Stat(filepath.Join("..", f)); err == nil {
				files = append(files, f)
			}
		}
	}
	return files
}

func readRepo(t *testing.T, file string) string {
	t.Helper()
	b, err := os.ReadFile(filepath.Join("..", file))
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func hasPrefix(file string, prefixes []string) bool {
	return slices.ContainsFunc(prefixes, func(p string) bool { return file == p || strings.HasPrefix(file, p) })
}

var fence = regexp.MustCompile("(?s)```.*?```")

func docShape(text string) [3]int {
	var shape [3]int
	for _, line := range strings.Split(text, "\n") {
		switch {
		case strings.HasPrefix(line, "#"):
			shape[0]++
		case strings.HasPrefix(line, "```"):
			shape[1]++
		case strings.HasPrefix(line, "|"):
			shape[2]++
		}
	}
	return shape
}

func TestDocPairs(t *testing.T) {
	docs := tracked(t, "*.md")
	for _, doc := range docs {
		if hasPrefix(doc, unpairedDocs) {
			continue
		}
		base, zh := strings.CutSuffix(doc, "_zh.md")
		other := base + ".md"
		if !zh {
			other = strings.TrimSuffix(doc, ".md") + "_zh.md"
		}
		if !slices.Contains(docs, other) {
			t.Errorf("%s has no %s: documents come in pairs, name.md and name_zh.md", doc, other)
			continue
		}
		if zh {
			continue
		}
		if a, b := docShape(readRepo(t, doc)), docShape(readRepo(t, other)); a != b {
			t.Errorf("%s and %s differ in shape (headings, code fences, table rows %v vs %v): change both", doc, other, a, b)
		}
	}
}

func TestReadmeSize(t *testing.T) {
	for _, f := range []string{"README.md", "README_zh.md"} {
		if n := len(readRepo(t, f)); n > readmeBudget {
			t.Errorf("%s is %d bytes, over %d: keep it short and user-facing, and put platform quirks, privacy details and build steps in docs/", f, n, readmeBudget)
		}
	}
}

var (
	mdLink    = regexp.MustCompile(`\]\(([^)\s]+)\)`)
	codeSpan  = regexp.MustCompile("`([^`\n]+)`")
	repoPath  = regexp.MustCompile(`^[A-Za-z0-9_.\-/]+$`)
	goSymbol  = regexp.MustCompile(`^([a-z][a-z0-9/]*)\.([A-Z]\w*)(?:\.([A-Z]\w*))?$`)
	urlScheme = regexp.MustCompile(`^[a-z][a-z0-9+.-]*:`)
)

func TestDocReferences(t *testing.T) {
	tops := map[string]bool{}
	for _, f := range tracked(t) {
		if top, _, ok := strings.Cut(f, "/"); ok {
			tops[top] = true
		}
	}
	symbols := internalSymbols(t)
	for _, doc := range tracked(t, "*.md") {
		if strings.HasPrefix(doc, "third_party/") {
			continue
		}
		text := fence.ReplaceAllString(readRepo(t, doc), "")
		for _, m := range mdLink.FindAllStringSubmatch(text, -1) {
			target, _, _ := strings.Cut(m[1], "#")
			if target == "" || urlScheme.MatchString(m[1]) || target == "…" {
				continue
			}
			if _, err := os.Stat(filepath.Join("..", path.Dir(doc), target)); err != nil {
				t.Errorf("%s links to %s, which does not exist", doc, m[1])
			}
		}
		for _, m := range codeSpan.FindAllStringSubmatch(text, -1) {
			span := m[1]
			if top, _, ok := strings.Cut(span, "/"); ok && tops[top] && repoPath.MatchString(span) {
				if _, err := os.Stat(filepath.Join("..", strings.TrimSuffix(span, "/"))); err != nil && !ignored(span) {
					t.Errorf("%s names %s, which does not exist: the code is the truth, update the doc", doc, span)
				}
				continue
			}
			s := goSymbol.FindStringSubmatch(span)
			if s == nil {
				continue
			}
			names, ok := symbols[path.Base(s[1])]
			if !ok {
				continue
			}
			for _, name := range s[2:] {
				if name != "" && !names[name] {
					t.Errorf("%s names %s, which %s does not declare: the code is the truth, update the doc", doc, span, s[1])
					break
				}
			}
		}
	}
}

func ignored(file string) bool {
	return exec.Command("git", "-C", "..", "check-ignore", "-q", "--no-index", file).Run() == nil
}

func internalSymbols(t *testing.T) map[string]map[string]bool {
	t.Helper()
	symbols := map[string]map[string]bool{}
	err := filepath.WalkDir("internal", func(p string, d os.DirEntry, err error) error {
		if err != nil || d.IsDir() || !strings.HasSuffix(p, ".go") || strings.HasSuffix(p, "_test.go") {
			return err
		}
		f, err := parser.ParseFile(token.NewFileSet(), p, nil, parser.SkipObjectResolution)
		if err != nil {
			return err
		}
		names := symbols[f.Name.Name]
		if names == nil {
			names = map[string]bool{}
			symbols[f.Name.Name] = names
		}
		ast.Inspect(f, func(n ast.Node) bool {
			switch n := n.(type) {
			case *ast.FuncDecl:
				names[n.Name.Name] = true
			case *ast.TypeSpec:
				names[n.Name.Name] = true
			case *ast.ValueSpec:
				for _, id := range n.Names {
					names[id.Name] = true
				}
			case *ast.Field:
				for _, id := range n.Names {
					names[id.Name] = true
				}
			}
			return true
		})
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	return symbols
}

func TestProtocolDocs(t *testing.T) {
	var fixtures map[string]any
	if err := json.Unmarshal([]byte(readRepo(t, "protocol/fixtures.json")), &fixtures); err != nil {
		t.Fatal(err)
	}
	words := map[string]bool{}
	var walk func(v any)
	walk = func(v any) {
		switch v := v.(type) {
		case map[string]any:
			if typ, _ := v["type"].(string); strings.HasPrefix(typ, "future-") {
				return
			}
			for k, x := range v {
				if !slices.Contains(unknownFields, k) {
					words[k] = true
				}
				if s, ok := x.(string); ok && k == "type" {
					words[s] = true
				}
				walk(x)
			}
		case []any:
			for _, x := range v {
				walk(x)
			}
		}
	}
	for _, part := range []string{"events", "commands"} {
		walk(fixtures[part])
	}
	for _, doc := range []string{"docs/engine-protocol.md", "docs/engine-protocol_zh.md"} {
		text := readRepo(t, doc)
		for w := range words {
			if !strings.Contains(text, "`"+w) && !strings.Contains(text, `"`+w+`"`) {
				t.Errorf("%s does not describe %q from protocol/fixtures.json: a protocol change updates the fixtures, all four implementations and this document together", doc, w)
			}
		}
	}
}

func TestCatalogKeysUsed(t *testing.T) {
	var en map[string]any
	if err := json.Unmarshal([]byte(readRepo(t, "app/locales/en.json")), &en); err != nil {
		t.Fatal(err)
	}
	var code strings.Builder
	for _, f := range tracked(t, "app/*.go") {
		if !strings.HasSuffix(f, "_gen.go") {
			code.WriteString(readRepo(t, f))
		}
	}
	src := code.String()
	for key := range en {
		if strings.HasPrefix(key, "@") || strings.HasPrefix(key, "mygo.") {
			continue
		}
		method := string(unicode.ToUpper(rune(key[0]))) + key[1:]
		if !regexp.MustCompile(`\.`+regexp.QuoteMeta(method)+`\b`).MatchString(src) && !strings.Contains(src, `"`+key+`"`) {
			t.Errorf("app/locales: nothing uses %q; remove it from all five catalogs and run go tool mygo generate", key)
		}
	}
}

func TestTrackedFiles(t *testing.T) {
	for _, f := range tracked(t) {
		if slices.Contains(mediaExtensions, strings.ToLower(path.Ext(f))) && !hasPrefix(f, mediaAllowed) {
			t.Errorf("%s: no recordings in the repository (copyrighted media stays out); bench/media/ is ignored for yours", f)
		}
	}
	out, err := exec.Command("git", "-C", "..", "grep", "-nIE", "--untracked", "--exclude-standard", secretPattern.String()).Output()
	if err == nil {
		t.Errorf("these look like secrets; keys stay out of the repository:\n%s", out)
	} else if e, ok := err.(*exec.ExitError); !ok || e.ExitCode() != 1 {
		t.Fatal(fmt.Errorf("git grep: %w", err))
	}
}
