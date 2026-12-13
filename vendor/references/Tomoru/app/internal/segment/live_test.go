package segment

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"tomoru/internal/engine"
	"tomoru/internal/lang"
)

func TestLive(t *testing.T) {
	spec := os.Getenv("TOMORU_LIVE")
	if spec == "" {
		t.Skip(`set TOMORU_LIVE="zh:/path/to/zh.wav" to run, TOMORU_LIVE_VOICE=0 for no voice activity (docs/development.md); it plays the recording aloud`)
	}
	code, wav, _ := strings.Cut(spec, ":")
	bin, err := engine.Path(filepath.Join("..", "..", "resources"))
	if err != nil {
		t.Fatal(err)
	}
	useVoice := os.Getenv("TOMORU_LIVE_VOICE") != "0"
	var mu sync.Mutex
	s := New(Config{CommitVolatileSentences: true})
	lastOff, listening := 0.0, make(chan struct{})
	var log []string
	act := func(acts []Action) {
		for _, a := range acts {
			log = append(log, fmt.Sprintf("%-8s +%.2fs  %s", a.Commit.Reason, s.clock-lastOff, a.Commit.Text))
		}
	}
	proc, err := engine.Listen(bin, engine.ListenOptions{Locale: lang.Locale(code)}, func(ev engine.Event) {
		mu.Lock()
		defer mu.Unlock()
		switch ev.Type {
		case "state":
			if ev.State == "listening" {
				close(listening)
			}
		case "voice":
			if !ev.On {
				lastOff = ev.T
			}
			if useVoice {
				act(s.Voice(ev.On, ev.T))
			}
		case "clock":
			act(s.Tick(ev.T))
		case "result":
			if ev.Final {
				var toks []Token
				for _, tok := range ev.Tokens {
					if tok.Start != nil {
						toks = append(toks, Token{Text: tok.Text, Start: *tok.Start, End: *tok.End})
					}
				}
				act(s.Final(toks))
			} else {
				act(s.Volatile(vol(ev.Text(), ev.Start), ev.End, 0))
			}
		}
	})
	if err != nil {
		t.Fatal(err)
	}
	defer proc.Stop()
	<-listening
	time.Sleep(500 * time.Millisecond)
	if out, err := exec.Command("afplay", wav).CombinedOutput(); err != nil {
		t.Fatalf("afplay: %v %s", err, out)
	}
	time.Sleep(4 * time.Second)
	mu.Lock()
	defer mu.Unlock()
	t.Logf("%s voice=%v\n  %s", code, useVoice, strings.Join(log, "\n  "))
}
