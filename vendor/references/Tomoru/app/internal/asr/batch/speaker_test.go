package batch

import (
	"testing"

	"tomoru/internal/engine"
)

type fixedTurns struct {
	at, last int64
	spk      int
	fired    bool
}

func (f *fixedTurns) Observe(pcm []byte, at int64) { f.last = at + int64(len(pcm)/2) }

func (f *fixedTurns) Poll() (int64, int, bool) {
	if !f.fired && f.last >= f.at {
		f.fired = true
		return f.at, f.spk, true
	}
	return 0, 0, false
}

func TestTurnCutsStretch(t *testing.T) {
	var evs []engine.Event
	dec := newFake()
	r := &Runner{dec: dec, caps: caps, on: func(e engine.Event) { evs = append(evs, e) }}
	r.turns = &fixedTurns{at: int64(3 * rate), spk: 2}
	if err := feed(r, [][2]float64{{1, 6}}, 7); err != nil {
		t.Fatal(err)
	}
	var finals []engine.Event
	for _, e := range of(evs, "result") {
		if e.Final {
			finals = append(finals, e)
		}
	}
	if len(finals) < 2 {
		t.Fatalf("%d final results, want the stretch cut in two", len(finals))
	}
	var cut, rest bool
	for _, f := range finals {
		if f.Speaker == 0 && f.End > 2.5 && f.End <= 3.05 {
			cut = true
		}
		if f.Speaker == 2 && f.Start >= 2.9 {
			rest = true
		}
	}
	if !cut {
		t.Errorf("no final ended at the turn: %v", finals)
	}
	if !rest {
		t.Errorf("the second voice never got a stretch of its own: %v", finals)
	}
}

func TestNoTurnsKeepsStretch(t *testing.T) {
	evs, _, _ := run(t, [][2]float64{{1, 3}}, 5)
	var finals []engine.Event
	for _, e := range of(evs, "result") {
		if e.Final {
			finals = append(finals, e)
			if e.Speaker != 0 {
				t.Errorf("speaker %d without a tracker", e.Speaker)
			}
		}
	}
	if len(finals) != 1 {
		t.Errorf("%d final results", len(finals))
	}
}

func TestFirstSpeakerLabelsWithoutCut(t *testing.T) {
	var evs []engine.Event
	dec := newFake()
	r := &Runner{dec: dec, caps: caps, on: func(e engine.Event) { evs = append(evs, e) }}
	r.turns = &fixedTurns{at: 0, spk: 1}
	if err := feed(r, [][2]float64{{1, 3.2}}, 4); err != nil {
		t.Fatal(err)
	}
	var labelled int
	for _, e := range of(evs, "result") {
		if e.Final && e.Speaker == 1 {
			labelled++
		}
	}
	if labelled == 0 {
		t.Fatalf("the first voice never got a name: %v", of(evs, "result"))
	}
}
