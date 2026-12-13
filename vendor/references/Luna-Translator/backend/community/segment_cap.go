package community

import (
	"fmt"
	"os"
	"slices"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"

	"simultrans/core"
)

const (
	// DefaultMaxSegmentSeconds bounds how long one source segment may stay open
	// while the upstream provider has not finalized it (continuous audio with no
	// silence). Zero disables the cap.
	DefaultMaxSegmentSeconds = 45
	// MinMaxSegmentSeconds is the smallest accepted non-zero cap; shorter values
	// would cut sentences mid-thought.
	MinMaxSegmentSeconds = 10

	// inputBytesPerMs is mono 16 kHz PCM16, the community relay input format.
	inputBytesPerMs = 32
)

// maxSegmentSecondsFromEnv reads MAX_SEGMENT_SECONDS. Unset or invalid values
// use the default, 0 disables the cap and values below the minimum are raised.
func maxSegmentSecondsFromEnv() int {
	raw := strings.TrimSpace(os.Getenv("MAX_SEGMENT_SECONDS"))
	if raw == "" {
		return DefaultMaxSegmentSeconds
	}
	n, err := strconv.Atoi(raw)
	if err != nil || n < 0 {
		return DefaultMaxSegmentSeconds
	}
	if n > 0 && n < MinMaxSegmentSeconds {
		return MinMaxSegmentSeconds
	}
	return n
}

// segmentCap bounds the source segments of one provider stream. Providers
// report accumulated text in source_update and only commit a segment with
// source_done when they detect silence. When a segment stays open longer than
// maxMs of input audio, the cap commits the text up to the last clause boundary
// as a synthetic source_done whose Text is a prefix of the provider's own
// running text, so the cumulative-snapshot contract holds. When the provider
// later finalizes the same utterance, its source_done is trimmed to the text
// not already committed, so nothing is lost or duplicated.
//
// A segmentCap is used by one goroutine and never changes events while the
// provider finalizes before the cap is reached.
type forcedSegment struct {
	id    string
	start int
}

type segmentCap struct {
	maxMs int64

	committed   string // accumulated text already final for the client
	forced      bool   // committed extends past the provider's last final
	open        bool
	openMs      int64
	lastForced  int64 // end of the last forced segment, audio ms
	forcedCount int
	forcedSegs  []forcedSegment
	retiredIDs  []string
}

func newSegmentCap(seconds int) *segmentCap {
	if seconds <= 0 {
		return nil
	}
	return &segmentCap{maxMs: int64(seconds) * 1000}
}

func (c *segmentCap) retireAfter(prefixLen int) {
	keep := c.forcedSegs[:0]
	for _, seg := range c.forcedSegs {
		if seg.start >= prefixLen {
			if !slices.Contains(c.retiredIDs, seg.id) {
				c.retiredIDs = append(c.retiredIDs, seg.id)
			}
		} else {
			keep = append(keep, seg)
		}
	}
	c.forcedSegs = keep
}

func mergeReplaceIDs(existing, retired []string) []string {
	if len(retired) == 0 {
		return existing
	}
	out := slices.Clone(existing)
	for _, id := range retired {
		if !slices.Contains(out, id) {
			out = append(out, id)
		}
	}
	return out
}

// process returns the events to forward for e. nowMs is the input audio clock.
func (c *segmentCap) process(e core.Event, nowMs int64) []core.Event {
	if c == nil {
		return []core.Event{e}
	}
	switch e.Type {
	case "source_update":
		return c.update(e, nowMs)
	case "source_done":
		return c.done(e, nowMs)
	}
	return []core.Event{e}
}

func (c *segmentCap) update(e core.Event, nowMs int64) []core.Event {
	text := strings.TrimSpace(e.Text)
	if text == "" {
		return []core.Event{e}
	}
	if !strings.HasPrefix(text, c.committed) {
		// The provider revised text we already treated as final; follow it.
		// Keep only the part both versions agree on, cut back to a word or
		// clause boundary; any forced segment wholly past that prefix is retired.
		c.committed = strings.TrimRightFunc(safePrefix(text, c.committed), unicode.IsSpace)
		c.retireAfter(len(c.committed))
		c.forced = len(c.forcedSegs) > 0
		c.open = false
	}
	// All trimming uses unicode.IsSpace (as TrimSpace does) so that byte
	// offsets computed on pending map exactly onto text.
	pending := strings.TrimLeftFunc(text[len(c.committed):], unicode.IsSpace)
	base := len(text) - len(pending)
	if pending == "" {
		c.open = false
		if c.forced {
			return nil
		}
		return []core.Event{e}
	}
	trimUpdate := func(ev core.Event, rem string) core.Event {
		if c.forced && strings.TrimSpace(ev.SegmentText) != "" {
			ev.SegmentText = rem
		}
		return ev
	}
	if !c.open {
		c.open, c.openMs = true, nowMs
		return []core.Event{trimUpdate(e, pending)}
	}
	elapsed := nowMs - c.openMs
	if elapsed < c.maxMs {
		return []core.Event{trimUpdate(e, pending)}
	}
	cut := clauseCut(pending, elapsed >= 2*c.maxMs)
	if cut <= 0 {
		return []core.Event{trimUpdate(e, pending)}
	}
	end := base + cut
	committed := strings.TrimRightFunc(text[:end], unicode.IsSpace)
	chunk := strings.TrimSpace(pending[:cut])
	c.forcedCount++
	id := strings.TrimSpace(e.SegmentID)
	if id == "" {
		id = "seg"
	}
	start, stop := c.openMs, max(nowMs, c.openMs)
	// Derive from the provider event so metadata (TargetLanguage, InputOrigin,
	// UtteranceID, SpeechEpoch, ...) matches; override only what must differ.
	done := e
	done.Type = "source_done"
	done.Text = committed
	done.SegmentID = fmt.Sprintf("%s-cap%d", id, c.forcedCount)
	done.SegmentText = chunk
	done.ReplaceSegmentIDs = slices.Clone(c.retiredIDs)
	c.retiredIDs = nil
	done.StartMs, done.EndMs = &start, &stop
	c.forcedSegs = append(c.forcedSegs, forcedSegment{id: done.SegmentID, start: base})
	c.committed, c.forced, c.lastForced = committed, true, stop
	c.openMs = stop
	tail := strings.TrimSpace(text[end:])
	c.open = tail != ""
	if tail == "" {
		return []core.Event{done}
	}
	return []core.Event{done, trimUpdate(e, tail)}
}

func (c *segmentCap) done(e core.Event, nowMs int64) []core.Event {
	text := strings.TrimSpace(e.Text)
	if text == "" {
		return []core.Event{e}
	}
	forced, prefix := c.forced, c.committed
	c.committed, c.forced, c.open = text, false, false
	if !forced {
		e.ReplaceSegmentIDs = mergeReplaceIDs(e.ReplaceSegmentIDs, c.retiredIDs)
		c.forcedSegs, c.retiredIDs = nil, nil
		return []core.Event{e}
	}
	// If the provider's final no longer starts with the forced text (it
	// re-punctuated or corrected it), the already delivered part cannot be
	// matched exactly. Trim only the longest common prefix that ends at a word
	// or clause boundary, so a word is never cut in half; with no such
	// boundary the final is forwarded unchanged and superseded forced segments
	// are retired via ReplaceSegmentIDs.
	if !strings.HasPrefix(text, prefix) {
		prefix = strings.TrimRightFunc(safePrefix(text, prefix), unicode.IsSpace)
		c.retireAfter(len(prefix))
	}
	retired := c.retiredIDs
	surviving := len(c.forcedSegs) > 0
	c.forcedSegs, c.retiredIDs = nil, nil
	if prefix == "" || !surviving {
		if prefix != "" {
			if tail := strings.TrimSpace(text[len(prefix):]); tail != "" {
				e.SegmentText = tail
			}
		}
		e.ReplaceSegmentIDs = mergeReplaceIDs(e.ReplaceSegmentIDs, retired)
		return []core.Event{e}
	}
	tail := strings.TrimSpace(text[len(prefix):])
	if tail == "" && len(retired) == 0 {
		return nil // already delivered by the forced boundary
	}
	e.SegmentText = tail
	e.ReplaceSegmentIDs = mergeReplaceIDs(e.ReplaceSegmentIDs, retired)
	start := c.lastForced
	if e.StartMs != nil && *e.StartMs >= c.lastForced {
		start = *e.StartMs
	}
	stop := max(nowMs, start)
	if e.EndMs != nil && *e.EndMs >= start {
		stop = *e.EndMs
	}
	e.StartMs, e.EndMs = &start, &stop
	return []core.Event{e}
}

// clauseCut returns the byte length of the prefix of s to commit: just after
// the last clause or sentence punctuation, else before the last space. With
// force set and no boundary it commits everything.
func clauseCut(s string, force bool) int {
	runes := []rune(s)
	offsets := make([]int, len(runes)+1)
	for i, r := range runes {
		offsets[i+1] = offsets[i] + utf8.RuneLen(r)
	}
	for i := len(runes) - 1; i >= 0; i-- {
		r := runes[i]
		switch r {
		case '。', '！', '？', '；', '，', '、', '：', '…':
			return offsets[i+1]
		case '.', '!', '?', ';', ',', ':':
			if i == len(runes)-1 || runes[i+1] == ' ' || runes[i+1] == '\n' {
				return offsets[i+1]
			}
		}
	}
	if i := strings.LastIndexAny(s, " \t\n"); i > 0 {
		return i
	}
	if force {
		return len(s)
	}
	return 0
}

// safePrefix returns the longest common prefix of a and b that never splits a
// rune and ends at a word or clause boundary in both texts: at the end of the
// text, before whitespace or punctuation, or right after whitespace or CJK
// clause punctuation.
func safePrefix(a, b string) string {
	for p := len(commonPrefix(a, b)); p > 0; p-- {
		if boundaryAt(a, p) && boundaryAt(b, p) {
			return a[:p]
		}
	}
	return ""
}

func boundaryAt(s string, p int) bool {
	if p < len(s) && !utf8.RuneStart(s[p]) {
		return false
	}
	if p == len(s) {
		return true
	}
	next, _ := utf8.DecodeRuneInString(s[p:])
	if unicode.IsSpace(next) || unicode.IsPunct(next) {
		return true
	}
	last, _ := utf8.DecodeLastRuneInString(s[:p])
	return unicode.IsSpace(last) || strings.ContainsRune("。！？；，、：…", last)
}

func commonPrefix(a, b string) string {
	n := 0
	for n < len(a) && n < len(b) && a[n] == b[n] {
		n++
	}
	for n > 0 && n < len(a) && !utf8.RuneStart(a[n]) {
		n--
	}
	return a[:n]
}
