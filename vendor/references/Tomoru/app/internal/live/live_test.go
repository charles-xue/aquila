package live

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
	"unicode/utf8"

	"tomoru/internal/engine"
	"tomoru/internal/translate"
)

func newSession(cfg Config, onChange func(State)) *Session {
	s := newStartingSession(cfg, onChange)
	close(s.started)
	return s
}

type upper struct{}

func (upper) Translate(_ context.Context, r translate.Request, onDelta func(string)) (string, error) {
	if r.Draft {
		return "draft: " + r.Text, nil
	}
	onDelta("…")
	return "[" + r.Src + "→" + r.Tgt + "] " + r.Text, nil
}

type finalizes struct{ ts []float64 }

func (f *finalizes) Finalize(t float64) error { f.ts = append(f.ts, t); return nil }

func TestReplay(t *testing.T) {
	var mu sync.Mutex
	var last State
	s := newSession(Config{CommitVolatileSentences: true, Src: "ja", Tgt: "zh", Translator: upper{}}, func(st State) {
		mu.Lock()
		last = st
		mu.Unlock()
	})
	defer s.Stop()
	s.proc = &finalizes{}

	f, err := os.Open("../segment/testdata/ja-engine.jsonl")
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	sc.Buffer(nil, 1<<20)
	for sc.Scan() {
		var ev engine.Event
		if err := json.Unmarshal(sc.Bytes(), &ev); err != nil {
			t.Fatal(err)
		}
		if ev.Type != "hello" {
			s.handle(ev)
		}
	}

	want := []string{"みなさん、こんばんは。", "今日は新しいゲームを最後までクリアしたいと思います。", "コメントもどんどん書いてくださいね。"}
	deadline := time.Now().Add(2 * time.Second)
	for {
		mu.Lock()
		st := last
		mu.Unlock()
		done := len(st.Lines) == len(want)
		for i, l := range st.Lines {
			done = done && l.ID == i+1 && l.Src == want[i] && l.Done() && l.Tgt == "[ja→zh] "+want[i]
		}
		timed := st.Stats.Latency.EndToEnd.N == len(want)
		if done && timed && st.Phase == PhaseListening && st.Pending == "" {
			return
		}
		if time.Now().After(deadline) {
			var lines []string
			for _, l := range st.Lines {
				lines = append(lines, l.Src+" => "+l.Tgt)
			}
			t.Fatalf("phase %q, pending %q, %d timed from their end, lines:\n%s", st.Phase, st.Pending, st.Stats.Latency.EndToEnd.N, strings.Join(lines, "\n"))
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func TestNoTranslator(t *testing.T) {
	var got lifecycleLog
	drafted := false
	s := newSession(Config{CommitVolatileSentences: true, Src: "ja", Tgt: "zh", Draft: true, OnLine: got.onLine}, func(st State) {
		got.onState(st)
		got.mu.Lock()
		drafted = drafted || st.Draft != ""
		got.mu.Unlock()
	})
	s.proc = &finalizes{}
	f, err := os.Open("../segment/testdata/ja-engine.jsonl")
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	sc.Buffer(nil, 1<<20)
	for sc.Scan() {
		var ev engine.Event
		if err := json.Unmarshal(sc.Bytes(), &ev); err != nil {
			t.Fatal(err)
		}
		if ev.Type != "hello" {
			s.handle(ev)
		}
	}
	want := []string{"みなさん、こんばんは。", "今日は新しいゲームを最後までクリアしたいと思います。", "コメントもどんどん書いてくださいね。"}
	waitFor(t, &got.mu, func() bool { return got.completed() == len(want) })
	s.Stop()
	s.wait()
	checkLifecycle(t, got.events, len(want))
	for _, e := range got.events {
		if e.Kind == LineProgress || e.Kind == LineCompleted && (e.Line.Tgt != "" || e.Line.Err != nil || e.Line.Draft != "") {
			t.Errorf("event %+v", e)
		}
	}
	st := got.state
	if len(st.Lines) != len(want) {
		t.Fatalf("lines %+v", st.Lines)
	}
	for i, l := range st.Lines {
		if l.Src != want[i] || !l.Done() || l.Tgt != "" || l.Err != nil {
			t.Errorf("line %d: %+v", i, l)
		}
	}
	lat := st.Stats.Latency
	if drafted || st.Stats.Lines != len(want) || st.Stats.Chars != 0 || st.Stats.Failed != 0 ||
		lat.FirstTranslation.N != 0 || lat.Translation.N != 0 || lat.EndToEnd.N != 0 || lat.Queue.N != 0 {
		t.Errorf("drafted %v, stats %+v", drafted, st.Stats)
	}
}

func TestDraft(t *testing.T) {
	var mu sync.Mutex
	var drafts []string
	var last State
	s := newSession(Config{CommitVolatileSentences: true, Src: "ja", Tgt: "zh", Translator: upper{}, Draft: true}, func(st State) {
		mu.Lock()
		defer mu.Unlock()
		if st.Draft != "" && (len(drafts) == 0 || drafts[len(drafts)-1] != st.Draft) {
			drafts = append(drafts, st.Draft)
		}
		last = st
	})
	defer s.Stop()
	s.proc = &finalizes{}
	s.handle(engine.Event{Type: "result", Start: 0, End: 1, Tokens: []engine.Token{{Text: "今日は新しいゲーム"}}})
	waitFor(t, &mu, func() bool { return len(drafts) == 1 })
	if drafts[0] != "draft: 今日は新しいゲーム" {
		t.Fatalf("drafts %q", drafts)
	}
	s.handle(engine.Event{Type: "result", Start: 0, End: 1.2, Tokens: []engine.Token{{Text: "今日は新しいゲームを"}}})
	time.Sleep(50 * time.Millisecond)
	mu.Lock()
	if len(drafts) != 1 {
		t.Errorf("drafts %q", drafts)
	}
	mu.Unlock()
	s.handle(engine.Event{Type: "result", Start: 0, End: 2, Tokens: []engine.Token{{Text: "今日は新しいゲームをやります。"}}})
	waitFor(t, &mu, func() bool { return len(last.Lines) == 1 && last.Lines[0].Done() })
	if l := last.Lines[0]; l.Draft != "draft: 今日は新しいゲーム" || last.Draft != "" {
		t.Errorf("line %+v, draft %q", l, last.Draft)
	}
}

func waitFor(t *testing.T, mu *sync.Mutex, ok func() bool) {
	t.Helper()
	for deadline := time.Now().Add(2 * time.Second); ; time.Sleep(5 * time.Millisecond) {
		mu.Lock()
		done := ok()
		mu.Unlock()
		if done {
			return
		}
		if time.Now().After(deadline) {
			t.Fatal("timed out")
		}
	}
}

type glossed struct{ upper }

func (g glossed) Translate(ctx context.Context, r translate.Request, onDelta func(string)) (string, error) {
	out, err := g.upper.Translate(ctx, r, onDelta)
	for _, t := range r.Terms {
		out += " {" + t.Src + "→" + t.Tgt + "}"
	}
	return out, err
}

func TestTerms(t *testing.T) {
	terms := func(text string) (string, []translate.Term) {
		text = strings.ReplaceAll(text, "ゲーム", "ゲイム")
		if strings.Contains(text, "ゲイム") {
			return text, []translate.Term{{Src: "ゲイム", Tgt: "游戏"}}
		}
		return text, nil
	}
	var mu sync.Mutex
	var last State
	pendings := map[string]bool{}
	s := newSession(Config{CommitVolatileSentences: true, Src: "ja", Tgt: "zh", Translator: glossed{}, Terms: terms}, func(st State) {
		mu.Lock()
		last = st
		pendings[st.Pending] = true
		mu.Unlock()
	})
	defer s.Stop()
	s.proc = &finalizes{}
	f, err := os.Open("../segment/testdata/ja-engine.jsonl")
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	sc.Buffer(nil, 1<<20)
	for sc.Scan() {
		var ev engine.Event
		if err := json.Unmarshal(sc.Bytes(), &ev); err != nil {
			t.Fatal(err)
		}
		if ev.Type != "hello" {
			s.handle(ev)
		}
	}
	const src = "今日は新しいゲイムを最後までクリアしたいと思います。"
	want := "[ja→zh] " + src + " {ゲイム→游戏}"
	deadline := time.Now().Add(2 * time.Second)
	for {
		mu.Lock()
		st := last
		mu.Unlock()
		if len(st.Lines) == 3 && st.Lines[1].Src == src && st.Lines[1].BeforeGlossary == strings.ReplaceAll(src, "ゲイム", "ゲーム") && st.Lines[0].BeforeGlossary == "" &&
			st.Lines[1].Tgt == want && st.Lines[2].Done() && !strings.Contains(st.Lines[2].Tgt, "{") {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("lines %+v", st.Lines)
		}
		time.Sleep(10 * time.Millisecond)
	}
	mu.Lock()
	defer mu.Unlock()
	for p := range pendings {
		if strings.Contains(p, "ゲーム") {
			t.Errorf("pending %q", p)
		}
	}
}

func TestStats(t *testing.T) {
	var mu sync.Mutex
	var last State
	s := newSession(Config{CommitVolatileSentences: true, Src: "ja", Tgt: "zh", Translator: upper{}}, func(st State) {
		mu.Lock()
		defer mu.Unlock()
		last = st
	})
	defer s.Stop()
	s.proc = &finalizes{}
	s.handle(engine.Event{Type: "voice", On: true, T: 1})
	s.handle(engine.Event{Type: "voice", On: true, T: 1.5})
	s.handle(engine.Event{Type: "voice", On: false, T: 3})
	s.handle(engine.Event{Type: "voice", On: true, T: 4})
	s.handle(engine.Event{Type: "voice", On: false, T: 4.5})
	s.handle(engine.Event{Type: "result", Start: 0, End: 2, Tokens: []engine.Token{{Text: "今日はいい天気です。明日も晴れます。"}}})
	waitFor(t, &mu, func() bool { return len(last.Lines) == 2 && last.Lines[1].Done() })
	want := 0
	for _, l := range last.Lines {
		want += utf8.RuneCountInString(strings.ReplaceAll(l.Tgt, " ", ""))
	}
	if st := last.Stats; st.Lines != 2 || st.SpeechSeconds != 2.5 || st.Chars != want {
		t.Errorf("stats %+v, want 2 lines, 2.5 s, %d letters", st, want)
	}
}

func TestLatency(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		time.Sleep(30 * time.Millisecond)
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"大家好。\"}}]}\n\n")
		fmt.Fprint(w, "data: {\"choices\":[],\"usage\":{\"prompt_tokens\":32,\"completion_tokens\":2}}\n\ndata: [DONE]\n\n")
	}))
	defer srv.Close()
	var mu sync.Mutex
	var last State
	tr := &translate.Endpoint{URL: srv.URL, Model: "m", Format: translate.Index, Llama: true}
	s := newSession(Config{CommitVolatileSentences: true, Src: "ja", Tgt: "zh", Translator: tr}, func(st State) {
		mu.Lock()
		last = st
		mu.Unlock()
	})
	defer s.Stop()
	s.proc = &finalizes{}

	at := func(v float64) *float64 { return &v }
	s.handle(engine.Event{Type: "clock", T: 1})
	s.handle(engine.Event{Type: "voice", On: true, T: 1})
	time.Sleep(50 * time.Millisecond)
	s.handle(engine.Event{Type: "result", Start: 1, End: 1.05, Tokens: []engine.Token{{Text: "皆さん"}}})
	s.handle(engine.Event{Type: "result", Final: true, Start: 1, End: 1.02, Tokens: []engine.Token{{Text: "皆さん", Start: at(1), End: at(1.01)}, {Text: "こんばんは。", Start: at(1.01), End: at(1.02)}}})

	deadline := time.Now().Add(2 * time.Second)
	for {
		mu.Lock()
		st := last.Stats
		mu.Unlock()
		if st.Latency.Translation.N == 1 && st.InTokens > 0 {
			l := st.Latency
			if l.FirstText.N != 1 || l.FirstText.SumMs < 50 || l.FirstText.SumMs > 500 {
				t.Errorf("first text %+v", l.FirstText)
			}
			if l.Final.N != 1 || l.Final.SumMs < 30 {
				t.Errorf("final %+v", l.Final)
			}
			if l.FirstTranslation.N != 1 || l.FirstTranslation.SumMs < 30 || l.EndToEnd.N != 1 || l.EndToEnd.SumMs < l.FirstTranslation.SumMs+30 {
				t.Errorf("translation %+v, end to end %+v", l.FirstTranslation, l.EndToEnd)
			}
			if st.InTokens != 32 || st.OutTokens != 2 || st.Lines != 1 || st.Chars != 4 || st.Failed != 0 {
				t.Errorf("stats %+v", st)
			}
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("stats %+v", st)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

type held struct{ hold chan struct{} }

func (h held) Translate(ctx context.Context, r translate.Request, onDelta func(string)) (string, error) {
	if strings.HasPrefix(r.Text, "今日") {
		select {
		case <-h.hold:
		case <-ctx.Done():
			return "", ctx.Err()
		}
	}
	onDelta(r.Text)
	return r.Text, nil
}

func TestParallel(t *testing.T) {
	for _, parallel := range []int{0, 2} {
		var mu sync.Mutex
		var last State
		tr := held{make(chan struct{})}
		s := newSession(Config{CommitVolatileSentences: true, Src: "ja", Tgt: "zh", Translator: tr, Parallel: parallel}, func(st State) {
			mu.Lock()
			defer mu.Unlock()
			last = st
		})
		s.proc = &finalizes{}
		s.handle(engine.Event{Type: "result", Start: 0, End: 2, Tokens: []engine.Token{{Text: "今日はいい天気です。明日も晴れます。"}}})
		time.Sleep(100 * time.Millisecond)
		mu.Lock()
		second := len(last.Lines) == 2 && last.Lines[1].Done() && !last.Lines[0].Done()
		mu.Unlock()
		if second != (parallel > 1) {
			t.Errorf("parallel %d: the second translated while the first was held: %v", parallel, second)
		}
		close(tr.hold)
		waitFor(t, &mu, func() bool {
			return len(last.Lines) == 2 && last.Lines[0].Done() && last.Lines[1].Done() && last.Stats.Latency.Queue.N == 2
		})
		s.Stop()
	}
}

type stuck struct {
	mu               sync.Mutex
	drafts, canceled int
}

func (s *stuck) Translate(ctx context.Context, r translate.Request, onDelta func(string)) (string, error) {
	if !r.Draft {
		return r.Text, nil
	}
	s.mu.Lock()
	s.drafts++
	first := s.drafts == 1
	s.mu.Unlock()
	if first {
		<-ctx.Done()
		s.mu.Lock()
		s.canceled++
		s.mu.Unlock()
		return "", ctx.Err()
	}
	return "draft: " + r.Text, nil
}

func TestDraftDropped(t *testing.T) {
	var mu sync.Mutex
	var last State
	tr := &stuck{}
	s := newSession(Config{CommitVolatileSentences: true, Src: "ja", Tgt: "zh", Translator: tr, Draft: true}, func(st State) {
		mu.Lock()
		defer mu.Unlock()
		last = st
	})
	defer s.Stop()
	s.proc = &finalizes{}
	s.handle(engine.Event{Type: "result", Start: 0, End: 1, Tokens: []engine.Token{{Text: "今日は新しいゲーム"}}})
	s.handle(engine.Event{Type: "result", Start: 0, End: 2, Tokens: []engine.Token{{Text: "今日は新しいゲームをやります。"}}})
	time.Sleep(draftEvery + 50*time.Millisecond)
	s.handle(engine.Event{Type: "result", Start: 0, End: 3, Tokens: []engine.Token{{Text: "今日は新しいゲームをやります。明日もゲームをします"}}})
	waitFor(t, &mu, func() bool { return last.Draft == "draft: 明日もゲームをします" })
	tr.mu.Lock()
	defer tr.mu.Unlock()
	if tr.drafts != 2 || tr.canceled != 1 {
		t.Errorf("%d drafts, %d dropped", tr.drafts, tr.canceled)
	}
}

type warmed struct {
	upper
	n atomic.Int32
}

func (w *warmed) Warm(context.Context) { w.n.Add(1) }

func TestWarm(t *testing.T) {
	tr := &warmed{}
	s := newSession(Config{CommitVolatileSentences: true, Src: "ja", Tgt: "zh", Translator: tr}, func(State) {})
	defer s.Stop()
	s.proc = &finalizes{}
	s.handle(engine.Event{Type: "voice", On: true, T: 1})
	s.handle(engine.Event{Type: "voice", On: true, T: 1.5})
	s.handle(engine.Event{Type: "voice", On: false, T: 3})
	s.handle(engine.Event{Type: "voice", On: true, T: 4})
	deadline := time.Now().Add(2 * time.Second)
	for tr.n.Load() != 3 && time.Now().Before(deadline) {
		time.Sleep(5 * time.Millisecond)
	}
	if n := tr.n.Load(); n != 3 {
		t.Errorf("warmed %d times", n)
	}
}

func TestHint(t *testing.T) {
	hint := func(ev engine.Event) (float64, bool) { return ev.T - 1, ev.Type == "clock" && ev.T >= 3 }
	s := newSession(Config{Src: "zh", Tgt: "en", Translator: upper{}, Finalizer: hint}, func(State) {})
	f := &finalizes{}
	s.proc = f
	for _, t := range []float64{1, 2, 3, 4} {
		s.handle(engine.Event{Type: "clock", T: t})
	}
	s.Stop()
	s.wait()
	if !slices.Equal(f.ts, []float64{2, 3}) {
		t.Errorf("finalized %v", f.ts)
	}
}

func TestLanguages(t *testing.T) {
	var mu sync.Mutex
	var last State
	drafted := false
	s := newSession(Config{FinalsEndUtterances: true, Src: "auto", Tgt: "zh", Translator: upper{}, Draft: true}, func(st State) {
		mu.Lock()
		defer mu.Unlock()
		last, drafted = st, drafted || st.Draft != ""
	})
	defer s.Stop()
	final := func(text, heard string, at float64) {
		start, end := at, at+1
		s.handle(engine.Event{Type: "result", Final: true, Start: start, End: end, Lang: heard,
			Tokens: []engine.Token{{Text: text, Start: &start, End: &end}}})
	}
	final("Hello.", "", 0)
	final("오늘 방송 시작합니다.", "ko", 1)
	s.handle(engine.Event{Type: "result", Start: 2, End: 3, Lang: "zh", Tokens: []engine.Token{{Text: "我们BLG就是最强的我们"}}})
	waitFor(t, &mu, func() bool { return last.PendingLang == "zh" })
	final("我们BLG就是最强的。", "zh", 2)
	final("金になる。", "", 3)
	waitFor(t, &mu, func() bool {
		return len(last.Lines) == 4 && last.Lines[0].Done() && last.Lines[1].Done() && last.Lines[2].Done() && last.Lines[3].Done()
	})
	want := []Line{
		{Src: "Hello.", Tgt: "[→zh] Hello."},
		{Src: "오늘 방송 시작합니다.", Lang: "ko", Tgt: "[ko→zh] 오늘 방송 시작합니다."},
		{Src: "我们BLG就是最强的。", Lang: "zh", AsSaid: true},
		{Src: "金になる。", Tgt: "[→zh] 金になる。"},
	}
	for i, l := range last.Lines {
		if l.Src != want[i].Src || l.Lang != want[i].Lang || l.Tgt != want[i].Tgt || l.AsSaid != want[i].AsSaid || l.Err != nil {
			t.Errorf("line %d: %+v", i, l)
		}
	}
	if drafted {
		t.Error("drafted pending text in the language translated into")
	}
}

type speakers struct {
	mu      sync.Mutex
	asked   []int64
	stopped int
}

func (s *speakers) Observe([]byte, int64) {}

func (s *speakers) SpeakerIn(at, _ int64) int {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.asked = append(s.asked, at)
	if at >= 60*16000 {
		return 2
	}
	return 1
}

func (s *speakers) Stop() {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.stopped++
}

type dialogues struct {
	mu   sync.Mutex
	seen map[string]bool
}

func (d *dialogues) Translate(_ context.Context, r translate.Request, _ func(string)) (string, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if !r.Draft {
		d.seen[r.Text] = r.Dialogue
	}
	return r.Text, nil
}

func TestSpeakersOfStreamedLines(t *testing.T) {
	spk := &speakers{}
	tr := &dialogues{seen: map[string]bool{}}
	lines := make(chan Line, 4)
	var mu sync.Mutex
	var last State
	s := newSession(Config{CommitVolatileSentences: true, Src: "ja", Tgt: "zh", Translator: tr, Speakers: func() Speakers { return spk }, OnLine: func(e LineEvent) {
		if e.Kind == LineCommitted {
			lines <- e.Line
		}
	}}, func(st State) {
		mu.Lock()
		last = st
		mu.Unlock()
	})
	for i, said := range []string{"こんばんは。", "おはよう。"} {
		start, end := float64(10+51*i), float64(12+51*i)
		s.handle(engine.Event{Type: engine.EventResult, Start: start, End: end, Tokens: []engine.Token{{Text: said}}})
		select {
		case l := <-lines:
			if l.Speaker != i+1 {
				t.Errorf("speaker %d, asked at %v", l.Speaker, spk.asked)
			}
		case <-time.After(2 * time.Second):
			t.Fatal("no line")
		}
		s.handle(engine.Event{Type: engine.EventResult, Final: true, Start: start, End: end, Tokens: []engine.Token{{Text: said, Start: &start, End: &end}}})
	}
	mu.Lock()
	many := last.ManyVoices
	mu.Unlock()
	if !many {
		t.Error("two voices are not noted")
	}
	for deadline := time.Now().Add(2 * time.Second); ; {
		tr.mu.Lock()
		one, okOne := tr.seen["こんばんは。"]
		two, okTwo := tr.seen["おはよう。"]
		tr.mu.Unlock()
		if okOne && okTwo {
			if one || !two {
				t.Errorf("told a dialogue: first voice %v, second %v", one, two)
			}
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("lines not translated")
		}
		time.Sleep(10 * time.Millisecond)
	}
	s.Stop()
	spk.mu.Lock()
	defer spk.mu.Unlock()
	if spk.stopped == 0 {
		t.Error("the speakers outlive the session")
	}
}

func TestSpeakersOfOnePartial(t *testing.T) {
	spk := &speakers{}
	lines := make(chan Line, 4)
	s := newSession(Config{CommitVolatileSentences: true, Src: "ja", Tgt: "zh", Translator: upper{}, Speakers: func() Speakers { return spk }, OnLine: func(e LineEvent) {
		if e.Kind == LineCommitted {
			lines <- e.Line
		}
	}}, func(State) {})
	defer s.Stop()
	first, second := 10.0, 61.0
	s.handle(engine.Event{Type: engine.EventResult, Start: first, End: 62, Tokens: []engine.Token{{Text: "こんばんは。", Start: &first}, {Text: "おはよう。", Start: &second}}})
	for i := range 2 {
		select {
		case l := <-lines:
			if l.Speaker != i+1 {
				t.Errorf("%q: speaker %d, asked at %v", l.Src, l.Speaker, spk.asked)
			}
		case <-time.After(2 * time.Second):
			t.Fatal("no line")
		}
	}
}

func TestSpeakersStopWhenStartFails(t *testing.T) {
	spk := &speakers{}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := Start(Config{Context: ctx, Speakers: func() Speakers { return spk }}, func(State) {}); err == nil {
		t.Fatal("started with a canceled context")
	}
	spk.mu.Lock()
	defer spk.mu.Unlock()
	if spk.stopped == 0 {
		t.Error("the speakers outlive a session that never started")
	}
}
