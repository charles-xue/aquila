package main

import (
	"math"
	"testing"
)

func TestSolo(t *testing.T) {
	seg := func(from, to float64, spk int32) diarSegment { return diarSegment{Start: from, End: to, Speaker: spk} }
	for _, c := range []struct {
		name    string
		last    int
		after   float64
		fed     float64
		segs    []diarSegment
		at      float64
		speaker int
		ok      bool
	}{
		{"a voice that speaks alone", 0, -1, 10, []diarSegment{seg(0, 4, 1)}, 0, 1, true},
		{"the same voice again", 1, -1, 10, []diarSegment{seg(0, 4, 1)}, 0, 0, false},
		{"an interjection", 1, -1, 10, []diarSegment{seg(0, 5, 1), seg(5, 5.24, 2), seg(5.24, 8, 1)}, 0, 0, false},
		{"a turn after an interjection", 1, -1, 10, []diarSegment{seg(0, 5, 1), seg(5, 5.24, 2), seg(5.24, 9, 1), seg(9, 12, 2)}, 9, 2, true},
		{"a voice under another", 1, -1, 10, []diarSegment{seg(0, 5, 1), seg(4.4, 9, 2)}, 5, 2, true},
		{"both at once", 1, -1, 10, []diarSegment{seg(0, 5, 1), seg(4.4, 5.2, 2)}, 0, 0, false},
		{"a short voice at the end", 1, -1, 10, []diarSegment{seg(0, 5, 1), seg(5, 5.24, 2)}, 0, 0, false},
		{"after a turn is cut", 1, 4, 10, []diarSegment{seg(0, 4, 1), seg(4, 8, 2)}, 4.08, 2, true},
	} {
		d := diarizer{min: .4, after: c.after, fed: c.fed, speaker: c.last}
		at, spk, ok := d.solo(c.segs)
		if ok != c.ok || spk != c.speaker || math.Abs(at-c.at) > 0.09 {
			t.Errorf("%s: %v, %d, %v; want %v, %d, %v", c.name, at, spk, ok, c.at, c.speaker, c.ok)
		}
	}
}
