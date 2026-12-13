package diarize

import (
	"bufio"
	"errors"
	"fmt"
	"os"
	"slices"
	"strings"
	"testing"

	"tomoru/internal/engine"
)

func TestMain(m *testing.M) {
	if os.Getenv("TOMORU_FAKE_DIARIZER") != "" {
		fmt.Println(`{"type":"hello","protocol":1}`)
		fmt.Println(`{"type":"ready"}`)
		bufio.NewReader(os.Stdin).ReadString('\n')
		fmt.Println(`{"type":"error","code":"runtime-failed","message":"the GPU went away"}`)
		os.Exit(1)
	}
	os.Exit(m.Run())
}

func newTracker(turns chan turn) *Tracker { return &Tracker{turns: turns} }

func TestTrackerTurns(t *testing.T) {
	ch := make(chan turn, 4)
	tr := newTracker(ch)
	tr.started, tr.base = true, 1000
	ch <- turn{at: 1.21, speaker: 1}
	ch <- turn{at: 9.1, speaker: 2}
	ch <- turn{at: 9.1, speaker: 2}

	cut, spk, ok := tr.Poll()
	if !ok || spk != 1 || cut != 1000+int64(1.21*Rate) {
		t.Fatalf("first turn %d %d %v", cut, spk, ok)
	}
	cut, spk, ok = tr.Poll()
	if !ok || spk != 2 || cut != 1000+int64(9.1*Rate) {
		t.Fatalf("second turn %d %d %v", cut, spk, ok)
	}
	if _, _, ok := tr.Poll(); ok {
		t.Fatal("a repeated speaker counts as a turn")
	}
}

func TestSpeakerInWithoutPoll(t *testing.T) {
	ch := make(chan turn, 4)
	tr := newTracker(ch)
	tr.started, tr.base = true, 0
	ch <- turn{at: 1.21, speaker: 1}
	ch <- turn{at: 9.1, speaker: 2}
	if spk := tr.SpeakerIn(3*Rate, 5*Rate); spk != 1 {
		t.Errorf("3 to 5 seconds: speaker %d, want 1", spk)
	}
	if spk := tr.SpeakerIn(int64(8.5*Rate), 12*Rate); spk != 2 {
		t.Errorf("a line starting just before the turn: speaker %d, want 2", spk)
	}
	ch <- turn{at: 12, speaker: 1}
	if spk := tr.SpeakerIn(20*Rate, 20*Rate); spk != 1 {
		t.Errorf("20 seconds in: speaker %d, want 1", spk)
	}
	if got := len(tr.at); got != 3 {
		t.Errorf("%d turns recorded, want 3", got)
	}
}

func TestSpeakersNumberedAsHeard(t *testing.T) {
	ch := make(chan turn, 4)
	tr := newTracker(ch)
	tr.started = true
	ch <- turn{at: 1, speaker: 3}
	ch <- turn{at: 2, speaker: 4}
	ch <- turn{at: 3, speaker: 1}
	ch <- turn{at: 4, speaker: 3}
	var got []int
	for {
		_, spk, ok := tr.Poll()
		if !ok {
			break
		}
		got = append(got, spk)
	}
	if want := []int{1, 2, 3, 1}; !slices.Equal(got, want) {
		t.Errorf("speakers %v, want %v", got, want)
	}
}

func TestLateStoppedWhileLoading(t *testing.T) {
	release := make(chan struct{})
	arrived := make(chan struct{})
	l := StartLate(func() (*Tracker, error) {
		<-release
		defer close(arrived)
		return newTracker(make(chan turn, 1)), nil
	}, func(error) { t.Error("a stopped session reported a failure") })
	l.Observe([]byte{0, 0}, 0)
	l.Stop()
	close(release)
	<-arrived
	l.Observe([]byte{0, 0}, 1)
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.t != nil {
		t.Error("a stopped session took the tracker that arrived late")
	}
	if len(l.que) != 0 {
		t.Error("a stopped session buffered audio")
	}
}

func TestPushNeverWaits(t *testing.T) {
	c := &Client{p: &engine.Process{}, audio: make(chan string, behind)}
	pcm := make([]byte, 3200)
	for range behind {
		if err := c.Push(pcm); err != nil {
			t.Fatal(err)
		}
	}
	if err := c.Push(pcm); !errors.Is(err, errBehind) {
		t.Fatalf("a full queue gave %v", err)
	}
}

func TestLateKeepsTheNewest(t *testing.T) {
	release := make(chan struct{})
	tr := newTracker(make(chan turn, 1))
	l := StartLate(func() (*Tracker, error) {
		<-release
		return tr, nil
	}, func(err error) { t.Error(err) })
	defer l.Stop()
	for i := range 4 * behind {
		l.Observe(make([]byte, 3200), int64(i*1600))
	}
	close(release)
	for {
		l.mu.Lock()
		ready := l.t != nil
		l.mu.Unlock()
		if ready {
			break
		}
	}
	if want := int64((4*behind - behind/2) * 1600); tr.base != want {
		t.Errorf("replay starts at %d, want the newest %d samples kept from %d", tr.base, behind/2*1600, want)
	}
}

func TestLateReportsFailure(t *testing.T) {
	failed := make(chan error, 1)
	l := StartLate(func() (*Tracker, error) { return nil, errors.New("no runtime") }, func(err error) { failed <- err })
	defer l.Stop()
	if err := <-failed; err.Error() != "no runtime" {
		t.Errorf("reported %v", err)
	}
}

func TestEndedDiarizerLeavesNoSpeaker(t *testing.T) {
	t.Setenv("TOMORU_FAKE_DIARIZER", "1")
	tr, err := Open(os.Args[0], "", "", -1)
	if err != nil {
		t.Fatal(err)
	}
	defer tr.Stop()
	done := tr.client.p.Done()
	tr.client.turns <- turn{at: 0.5, speaker: 7}
	tr.Observe(make([]byte, 3200), 0)
	<-done
	tr.Observe(make([]byte, 3200), Rate)
	if tr.err == nil || !strings.Contains(tr.err.Error(), "the GPU went away") {
		t.Errorf("the reason is lost: %v", tr.err)
	}
	if got := []int{tr.SpeakerIn(Rate/2, Rate/2), tr.SpeakerIn(2*Rate, 2*Rate)}; !slices.Equal(got, []int{1, 0}) {
		t.Errorf("speakers %v before and after the diarizer ended", got)
	}
}
