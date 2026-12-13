package community

import (
	"context"
	"fmt"
	"net/http/httptest"
	"simultrans/core"
	"slices"
	"strings"
	"testing"
	"time"
	"unicode/utf8"

	"github.com/gorilla/websocket"
)

func upd(text string) core.Event { return core.Event{Type: "source_update", Text: text} }
func fin(text, seg string) core.Event {
	return core.Event{Type: "source_done", Text: text, SegmentText: seg, SegmentID: "item_1"}
}

func TestMaxSegmentSecondsFromEnv(t *testing.T) {
	for _, tc := range []struct {
		env  string
		want int
	}{{"", 45}, {"60", 60}, {"0", 0}, {"3", 10}, {"-5", 45}, {"abc", 45}} {
		t.Setenv("MAX_SEGMENT_SECONDS", tc.env)
		if got := maxSegmentSecondsFromEnv(); got != tc.want {
			t.Errorf("MAX_SEGMENT_SECONDS=%q: got %d, want %d", tc.env, got, tc.want)
		}
	}
	t.Setenv("MAX_SEGMENT_SECONDS", "")
	if FromEnv().MaxSegmentSeconds != DefaultMaxSegmentSeconds {
		t.Fatal("FromEnv must default the cap")
	}
}

func TestSegmentCapDisabledAndBelowCapAreUntouched(t *testing.T) {
	if newSegmentCap(0) != nil {
		t.Fatal("zero must disable the cap")
	}
	var disabled *segmentCap
	in := upd("hello, world")
	if out := disabled.process(in, 999999); len(out) != 1 || out[0].Text != in.Text || out[0].Type != in.Type {
		t.Fatalf("disabled cap altered event: %+v", out)
	}
	c := newSegmentCap(30)
	seq := []struct {
		e   core.Event
		now int64
	}{
		{upd("Hello, there"), 0}, {upd("Hello, there. How are you"), 10000},
		{fin("Hello, there. How are you?", "Hello, there. How are you?"), 25000},
		{upd("Hello, there. How are you? Fine, thanks"), 26000},
		{upd("Hello, there. How are you? Fine, thanks and you"), 50000}, // 24 s into this segment
		{fin("Hello, there. How are you? Fine, thanks and you.", "Fine, thanks and you."), 51000},
	}
	for i, s := range seq {
		out := c.process(s.e, s.now)
		if len(out) != 1 || out[0].Text != s.e.Text || out[0].SegmentText != s.e.SegmentText || out[0].SegmentID != s.e.SegmentID {
			t.Fatalf("step %d: event changed below cap: %+v", i, out)
		}
	}
}

func TestSegmentCapForcesClauseBoundaryThenTrimsProviderFinal(t *testing.T) {
	c := newSegmentCap(30)
	if out := c.process(upd("Alpha beta."), 1000); len(out) != 1 {
		t.Fatal("first update must pass through")
	}
	long := "Alpha beta. Gamma delta, epsilon zeta"
	out := c.process(upd(long), 31000)
	if len(out) != 2 || out[0].Type != "source_done" || out[1].Text != long {
		t.Fatalf("expected forced final plus original update, got %+v", out)
	}
	forced := out[0]
	if forced.Text != "Alpha beta. Gamma delta," || forced.SegmentText != "Alpha beta. Gamma delta," {
		t.Fatalf("cut must land on the last clause boundary: %+v", forced)
	}
	if forced.SegmentID != "seg-cap1" || *forced.StartMs != 1000 || *forced.EndMs != 31000 {
		t.Fatalf("forced segment id/timing: %+v", forced)
	}
	if !strings.HasPrefix(long, forced.Text) {
		t.Fatal("forced Text must stay a prefix of the provider's running text")
	}
	// Provider finally commits the whole utterance: only the tail is new.
	end := int64(40000)
	start := int64(500)
	f := fin("Alpha beta. Gamma delta, epsilon zeta eta.", "Alpha beta. Gamma delta, epsilon zeta eta.")
	f.StartMs, f.EndMs = &start, &end
	got := c.process(f, 40000)
	if len(got) != 1 || got[0].SegmentText != "epsilon zeta eta." || got[0].Text != f.Text || got[0].SegmentID != "item_1" {
		t.Fatalf("provider final must be trimmed to the uncommitted tail: %+v", got)
	}
	if *got[0].StartMs != 31000 || *got[0].EndMs != 40000 {
		t.Fatalf("tail timing must not overlap forced segment: %d-%d", *got[0].StartMs, *got[0].EndMs)
	}
	// A provider final adding nothing beyond the forced text is dropped.
	c2 := newSegmentCap(30)
	c2.process(upd("One two."), 0)
	c2.process(upd("One two. Three four."), 31000)
	if got := c2.process(fin("One two. Three four.", "One two. Three four."), 32000); got != nil {
		t.Fatalf("duplicate final must be suppressed: %+v", got)
	}
}

func TestSegmentCapCJKWithoutPunctuationWaitsThenHardCuts(t *testing.T) {
	c := newSegmentCap(30)
	c.process(upd("你好世界"), 0)
	if out := c.process(upd("你好世界继续说话"), 31000); len(out) != 1 {
		t.Fatalf("no boundary yet: must not cut mid-clause: %+v", out)
	}
	out := c.process(upd("你好世界继续说话不停"), 61000)
	if len(out) != 1 || out[0].Type != "source_done" || out[0].SegmentText != "你好世界继续说话不停" {
		t.Fatalf("2x cap must hard-cut: %+v", out)
	}
	out = c.process(upd("你好世界继续说话不停，然后"), 62000)
	if len(out) != 1 || out[0].Type != "source_update" {
		t.Fatalf("remainder starts a fresh segment: %+v", out)
	}
}

func TestSegmentCapRevisionBelowCommittedDoesNotPanic(t *testing.T) {
	c := newSegmentCap(10)
	c.process(upd("好的。继续"), 0)
	c.process(upd("好的。继续说，"), 11000)
	out := c.process(upd("好吧。重新"), 12000)
	if len(out) != 1 || out[0].Text != "好吧。重新" {
		t.Fatalf("revised text must pass through: %+v", out)
	}
}

func TestSegmentCapUnicodeSpaceOffsetsStayOnRuneBoundaries(t *testing.T) {
	for _, sp := range []string{"\u00a0", "\u3000"} {
		c := newSegmentCap(10)
		c.process(upd("甲，乙"), 0)
		c.process(upd("甲，乙"), 11000) // forced cut at "甲，"
		in := "甲，" + sp + "乙，丙"
		out := c.process(upd(in), 22000)
		for _, e := range out {
			if !utf8.ValidString(e.Text) || !utf8.ValidString(e.SegmentText) {
				t.Fatalf("%q: invalid UTF-8: %+v", sp, e)
			}
		}
		if len(out) != 2 || out[0].Text != "甲，"+sp+"乙，" || out[0].SegmentText != "乙，" || out[1].Text != in {
			t.Fatalf("%q: unexpected events: %+v", sp, out)
		}
	}
}

func TestSegmentCapRevisionThenFinalDoesNotMutilateWords(t *testing.T) {
	c := newSegmentCap(10)
	c.process(upd("hello world, and"), 0)
	out := c.process(upd("hello world, and more"), 11000)
	if len(out) != 2 || out[0].Text != "hello world," {
		t.Fatalf("expected forced cut: %+v", out)
	}
	c.process(upd("help me"), 12000)
	out = c.process(fin("help me", "help me"), 13000)
	if len(out) != 1 || out[0].SegmentText != "help me" {
		t.Fatalf("word was cut: %+v", out)
	}

	c = newSegmentCap(10)
	c.process(upd("好的。继续"), 0)
	c.process(upd("好的。继续说，"), 11000)
	c.process(upd("好吧。重新"), 12000)
	out = c.process(fin("好吧。重新", "好吧。重新"), 13000)
	if len(out) != 1 || out[0].SegmentText != "好吧。重新" {
		t.Fatalf("revised final was trimmed: %+v", out)
	}
}

func TestSegmentCapFinalRepunctuatedAfterForcedCutTrimsAtBoundary(t *testing.T) {
	c := newSegmentCap(10)
	c.process(upd("Alpha beta, gamma, delta"), 0)
	out := c.process(upd("Alpha beta, gamma, delta"), 11000)
	if len(out) == 0 || out[0].Text != "Alpha beta, gamma," {
		t.Fatalf("expected forced cut: %+v", out)
	}
	out = c.process(fin("Alpha beta. Gamma, delta.", "Alpha beta. Gamma, delta."), 12000)
	if len(out) != 1 {
		t.Fatalf("unexpected final: %+v", out)
	}
	if strings.Contains(out[0].SegmentText, "Alpha") || strings.Contains(out[0].SegmentText, "beta") {
		t.Fatalf("delivered text duplicated: %q", out[0].SegmentText)
	}
	// No common boundary: the final is forwarded untouched.
	c = newSegmentCap(10)
	c.process(upd("Alpha beta, gamma, delta"), 0)
	c.process(upd("Alpha beta, gamma, delta"), 11000)
	out = c.process(fin("Zulu yankee.", "Zulu yankee."), 12000)
	if len(out) != 1 || out[0].SegmentText != "Zulu yankee." {
		t.Fatalf("unrelated final changed: %+v", out)
	}
}

func TestSegmentCapForcedDoneKeepsProviderMetadata(t *testing.T) {
	c := newSegmentCap(10)
	mk := func(text string) core.Event {
		return core.Event{Type: "source_update", Text: text, SegmentID: "item_1", TargetLanguage: "en",
			InputOrigin: "system", UtteranceID: "u1", SpeechEpoch: 3, ReplaceSegmentIDs: []string{"x"}}
	}
	c.process(mk("one, two"), 0)
	out := c.process(mk("one, two three"), 11000)
	if len(out) != 2 {
		t.Fatalf("expected forced done: %+v", out)
	}
	d := out[0]
	if d.Type != "source_done" || d.TargetLanguage != "en" || d.InputOrigin != "system" || d.UtteranceID != "u1" || d.SpeechEpoch != 3 || d.ReplaceSegmentIDs != nil {
		t.Fatalf("metadata not preserved: %+v", d)
	}
}

// continuousProvider emits one extra sentence per second of audio and never
// finalizes until the input closes, like a provider that only endpoints on
// silence. finalEvery > 0 simulates natural pauses every N seconds.
type continuousProvider struct{ finalEvery int }

func (continuousProvider) Name() string { return "continuous" }
func (continuousProvider) Ready() bool  { return true }
func (p continuousProvider) Run(ctx context.Context, _ core.SessionConfig, audio <-chan []byte, events chan<- core.Event) error {
	var all, open string
	n := 0
	send := func(e core.Event) {
		select {
		case events <- e:
		case <-ctx.Done():
		}
	}
	send(core.Event{Type: "state", State: "ready"})
	for b := range audio {
		for i := 0; i < len(b)/32000; i++ {
			n++
			open += fmt.Sprintf(" Sentence %d.", n)
			send(core.Event{Type: "source_update", Text: strings.TrimSpace(all + open)})
			if p.finalEvery > 0 && n%p.finalEvery == 0 {
				all = strings.TrimSpace(all + open)
				send(core.Event{Type: "source_done", Text: all, SegmentText: strings.TrimSpace(open), SegmentID: fmt.Sprintf("item_%d", n)})
				open = ""
			}
		}
	}
	if strings.TrimSpace(open) != "" {
		all = strings.TrimSpace(all + open)
		send(core.Event{Type: "source_done", Text: all, SegmentText: strings.TrimSpace(open), SegmentID: "item_last"})
	}
	return nil
}

func relayDone(t *testing.T, maxSeconds, audioSeconds int, p core.Provider) []core.Event {
	t.Helper()
	app, err := New(Config{DataDir: t.TempDir(), Password: "a-long-deployment-test-password", Demo: true, MaxSegmentSeconds: maxSeconds})
	if err != nil {
		t.Fatal(err)
	}
	app.providers["openai"] = p
	server := httptest.NewServer(app)
	defer server.Close()
	status, ticket := request(t, app, "POST", "/api/consumer/ws/session", app.issueToken(), map[string]string{"provider": "openai"})
	if status != 200 {
		t.Fatalf("preflight: %d", status)
	}
	ws, _, err := websocket.DefaultDialer.Dial("ws"+strings.TrimPrefix(server.URL, "http")+"/ws/translate", nil)
	if err != nil {
		t.Fatal(err)
	}
	defer ws.Close()
	_ = ws.SetReadDeadline(time.Now().Add(20 * time.Second))
	_ = ws.WriteJSON(map[string]any{"type": "start", "provider": "openai", "sessionId": ticket["sessionId"], "ticket": ticket["ticket"], "sourceLanguage": "en", "targetLanguages": []string{"zh"}})
	var started core.Event
	if err := ws.ReadJSON(&started); err != nil || started.Type != "session_started" {
		t.Fatalf("session_started: %+v %v", started, err)
	}
	// Lock-step: the relay clock is input audio, so wait for each second's
	// text before sending the next to keep segment boundaries deterministic.
	var got []core.Event
	next := func() core.Event {
		var e core.Event
		if err := ws.ReadJSON(&e); err != nil {
			t.Fatal(err)
		}
		got = append(got, e)
		return e
	}
	for i := 1; i <= audioSeconds; i++ {
		if err := ws.WriteMessage(websocket.BinaryMessage, make([]byte, 32000)); err != nil {
			t.Fatal(err)
		}
		want := fmt.Sprintf("Sentence %d.", i)
		for {
			if e := next(); strings.HasPrefix(e.Type, "source_") && strings.HasSuffix(e.Text, want) {
				break
			}
		}
	}
	_ = ws.WriteJSON(map[string]string{"type": "stop"})
	for {
		if e := next(); e.Type == "state" && e.State == "finished" {
			return got
		}
	}
}

func finals(events []core.Event) (segments []string, last core.Event) {
	for _, e := range events {
		if e.Type == "source_done" {
			segments = append(segments, e.SegmentText)
			last = e
		}
	}
	return
}

func TestRelayLongContinuousAudioProducesBoundedSegments(t *testing.T) {
	const seconds = 200
	var want []string
	for i := 1; i <= seconds; i++ {
		want = append(want, fmt.Sprintf("Sentence %d.", i))
	}
	full := strings.Join(want, " ")

	events := relayDone(t, 30, seconds, continuousProvider{})
	segments, last := finals(events)
	if len(segments) < seconds/30 {
		t.Fatalf("expected >=%d bounded segments, got %d", seconds/30, len(segments))
	}
	if strings.Join(segments, " ") != full || last.Text != full {
		t.Fatalf("segments must reassemble the transcript exactly once:\n%q\n%q", strings.Join(segments, " "), full)
	}
	ids := map[string]bool{}
	for _, e := range events {
		if e.Type != "source_done" {
			continue
		}
		if ids[e.SegmentID] {
			t.Fatalf("duplicate segment id %q", e.SegmentID)
		}
		ids[e.SegmentID] = true
		if n := len(strings.Fields(e.SegmentText)); n > 62 {
			t.Fatalf("segment of %d sentences exceeds the cap", n/2)
		}
	}

	// Cap disabled: the legacy single unbounded block.
	segments, _ = finals(relayDone(t, 0, 60, continuousProvider{}))
	if len(segments) != 1 {
		t.Fatalf("disabled cap must not split, got %d segments", len(segments))
	}
}

func TestRelayNaturalPausesBeforeCapAreUnchanged(t *testing.T) {
	capped := relayDone(t, 30, 60, continuousProvider{finalEvery: 10})
	plain := relayDone(t, 0, 60, continuousProvider{finalEvery: 10})
	strip := func(events []core.Event) (out []string) {
		for _, e := range events {
			if strings.HasPrefix(e.Type, "source_") {
				out = append(out, fmt.Sprintf("%s|%s|%s|%s", e.Type, e.Text, e.SegmentText, e.SegmentID))
			}
		}
		return
	}
	if a, b := strip(capped), strip(plain); strings.Join(a, "\n") != strings.Join(b, "\n") || len(a) == 0 {
		t.Fatalf("events differ below the cap:\n%v\n%v", a, b)
	}
}

func TestSegmentCapTrimsUpdateSegmentTextAfterForcedCut(t *testing.T) {
	c := newSegmentCap(10)
	qwenUpd := func(full, preview string) core.Event {
		return core.Event{Type: "source_update", Text: full, SegmentID: "item_1", SegmentText: preview}
	}
	c.process(qwenUpd("今天讨论预算，", "今天讨论预算，"), 0)
	out := c.process(qwenUpd("今天讨论预算，然后讨论招聘", "今天讨论预算，然后讨论招聘"), 11000)
	if len(out) != 2 || out[0].Type != "source_done" || out[0].SegmentText != "今天讨论预算，" {
		t.Fatalf("expected forced done: %+v", out)
	}
	if out[1].Type != "source_update" || out[1].SegmentText != "然后讨论招聘" {
		t.Fatalf("trailing update must trim SegmentText to uncommitted tail: %+v", out[1])
	}
	// Subsequent update below the next cap must also trim SegmentText.
	out = c.process(qwenUpd("今天讨论预算，然后讨论招聘计划", "今天讨论预算，然后讨论招聘计划"), 14000)
	if len(out) != 1 || out[0].SegmentText != "然后讨论招聘计划" {
		t.Fatalf("subsequent update must keep SegmentText trimmed: %+v", out)
	}
	// Duplicate update adding nothing past the forced boundary is suppressed.
	c2 := newSegmentCap(10)
	c2.process(qwenUpd("第一句。", "第一句。"), 0)
	if got := c2.process(qwenUpd("第一句。", "第一句。"), 11000); len(got) != 1 || got[0].Type != "source_done" {
		t.Fatalf("expected single forced done: %+v", got)
	}
	if got := c2.process(qwenUpd("第一句。", "第一句。"), 12000); got != nil {
		t.Fatalf("empty-tail update after forced cut must be suppressed: %+v", got)
	}
}

func TestSegmentCapPopulatesTailTimelineWhenProviderOmitsTimestamps(t *testing.T) {
	c := newSegmentCap(30)
	c.process(upd("Alpha beta."), 1000)
	c.process(upd("Alpha beta. Gamma delta"), 31000)
	got := c.process(fin("Alpha beta. Gamma delta.", "Alpha beta. Gamma delta."), 40000)
	if len(got) != 1 || got[0].SegmentText != "Gamma delta." {
		t.Fatalf("expected trimmed tail: %+v", got)
	}
	if got[0].StartMs == nil || got[0].EndMs == nil || *got[0].StartMs != 31000 || *got[0].EndMs != 40000 {
		t.Fatalf("untimed provider tail must inherit [lastForced, nowMs]: %+v", got[0])
	}
}

func TestSegmentCapRevisionRetiresSupersededForcedSegments(t *testing.T) {
	c := newSegmentCap(10)
	c.process(upd("hello world, and"), 0)
	c.process(upd("hello world, and more"), 11000) // emits seg-cap1
	c.process(upd("help me"), 12000)
	got := c.process(fin("help me", "help me"), 13000)
	if len(got) != 1 || got[0].SegmentText != "help me" || !slices.Equal(got[0].ReplaceSegmentIDs, []string{"seg-cap1"}) {
		t.Fatalf("superseded forced segment must be retired via ReplaceSegmentIDs: %+v", got)
	}

	// Two forced cuts where only the second cut is revised away.
	c2 := newSegmentCap(10)
	c2.process(upd("Alpha beta,"), 0)
	c2.process(upd("Alpha beta, hello"), 11000)          // seg-cap1 = "Alpha beta,"
	c2.process(upd("Alpha beta, hello world, x"), 22000) // seg-cap2 = "hello world,"
	got = c2.process(fin("Alpha beta, help me.", "Alpha beta, help me."), 25000)
	if len(got) != 1 || got[0].SegmentText != "help me." || !slices.Equal(got[0].ReplaceSegmentIDs, []string{"seg-cap2"}) {
		t.Fatalf("only superseded second forced cut should be retired: %+v", got)
	}
}
