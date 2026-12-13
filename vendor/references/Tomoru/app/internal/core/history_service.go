package core

import (
	"log"
	"sync"
	"sync/atomic"
	"time"

	"tomoru/internal/history"
	"tomoru/internal/live"
)

type HistoryService struct {
	History        HistoryView
	dir            string
	work           *tasks
	changed        func()
	finished       *finishedLog
	policy         atomic.Pointer[historyPolicy]
	recording      *historyRun
	retryRuns      []*historyRun
	hist           *history.Writer
	writing        *historyPolicy
	writingRun     *historyRun
	histGen        int
	listed, purged bool
}

type historyPolicy struct {
	enabled bool
	head    history.Head
	epoch   uint64
}
type historyLine struct {
	line   live.Line
	policy *historyPolicy
}
type historyRun struct {
	mu       sync.Mutex
	next     int
	lastKept int
	lines    map[int]historyLine
}

func (s *HistoryService) configure(dir string, enabled bool, head history.Head) {
	s.dir = dir
	p := historyPolicy{enabled: enabled && dir != "", head: head}
	if old := s.policy.Load(); old != nil {
		p.epoch = old.epoch
		if old.enabled != p.enabled {
			p.epoch++
		}
		if *old == p {
			return
		}
	}
	s.policy.Store(&p)
	if !p.enabled {
		s.closeHistory()
	}
}

func (s *HistoryService) begin() *historyRun {
	s.closeHistory()
	if old := s.recording; old != nil {
		old.mu.Lock()
		if len(old.lines) > 0 {
			s.retryRuns = append(s.retryRuns, old)
		}
		old.mu.Unlock()
	}
	s.recording = &historyRun{next: 1, lines: map[int]historyLine{}}
	return s.recording
}

func (r *historyRun) accept(ev live.LineEvent, policy *historyPolicy) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if ev.Line.ID < r.next {
		return
	}
	entry, ok := r.lines[ev.Line.ID]
	if !ok {
		entry.policy = policy
	}
	entry.line = ev.Line
	r.lines[ev.Line.ID] = entry
}

func (s *HistoryService) drain() {
	for len(s.retryRuns) > 0 {
		r := s.retryRuns[0]
		if !s.drainRun(r) {
			return
		}
		r.mu.Lock()
		empty := len(r.lines) == 0
		r.mu.Unlock()
		if !empty {
			return
		}
		s.retryRuns = s.retryRuns[1:]
	}
	if s.recording != nil {
		s.drainRun(s.recording)
	}
}

func (s *HistoryService) drainRun(r *historyRun) bool {
	for {
		r.mu.Lock()
		entry, ok := r.lines[r.next]
		if !ok || !entry.line.Done() {
			r.mu.Unlock()
			return true
		}
		alreadyKept := entry.line.ID <= r.lastKept
		r.mu.Unlock()

		p, l := entry.policy, entry.line
		current := s.policy.Load()
		keep := !alreadyKept && p != nil && p.enabled && current != nil && current.enabled && p.epoch == current.epoch
		if keep {
			if s.hist == nil || s.hist.Broken() || s.writing != p || s.writingRun != r {
				s.replaceWriter(p, r, l.Start)
			}
			tgt, errText := l.Tgt, ""
			switch l.Outcome {
			case live.Canceled:
				if tgt == "" {
					tgt = l.Draft
				}
			case live.Skipped:
				errText = history.Skipped
			case live.Failed:
				errText = l.Err.Error()
			}
			heard := l.Lang
			if heard == p.head.Src {
				heard = ""
			}
			if err := s.hist.Add(history.Entry{KeptAt: time.Now(), Start: l.Start, End: l.End, Speaker: l.Speaker, Src: l.Src, BeforeGlossary: l.BeforeGlossary, HeardLang: heard, InTargetLang: l.AsSaid, Tgt: tgt, Err: errText}); err != nil {
				s.History.Err = err
				log.Println("history:", err)
				return false
			}
			s.History.Err = nil
			s.histChanged()
			s.changed()
		}
		r.mu.Lock()
		delete(r.lines, r.next)
		r.next++
		if keep {
			r.lastKept = l.ID
		}
		r.mu.Unlock()
	}
}

func (s *HistoryService) replaceWriter(p *historyPolicy, r *historyRun, said time.Time) {
	s.closeHistory()
	head := p.head
	head.Start = time.Now()
	if !said.IsZero() && said.Before(head.Start) {
		head.Start = said
	}
	s.hist = history.NewWriter(s.dir, head)
	s.writing, s.writingRun = p, r
}

func (s *HistoryService) closeHistory() {
	if s.hist == nil {
		return
	}
	s.hist, s.writing, s.writingRun = nil, nil, nil
	s.histChanged()
}

func (s *HistoryService) backfill(lines []live.Line) {
	r := s.recording
	if r == nil {
		return
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	for _, l := range lines {
		if l.ID <= r.lastKept {
			continue
		}
		if l.ID < r.next {
			r.next = l.ID
		}
		old, ok := r.lines[l.ID]
		if !ok {
			old.line = l
		}
		old.policy = s.policy.Load()
		r.lines[l.ID] = old
	}
}
