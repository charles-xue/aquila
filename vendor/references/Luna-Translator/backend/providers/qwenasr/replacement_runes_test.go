package qwenasr

import (
	"encoding/json"
	"math/rand"
	"strings"
	"testing"
	"unicode/utf8"
)

// Cantonese / CJK characters, including 4-byte supplementary-plane ones (𠮶 𡃁 𨋢 𠹺 𧕴).
var cutRuneCantonese = []rune("嘅咗冇哋喺佢啲嚟睇咁乜嘢唔係噉全新即时翻译工具今日我想同大家介绍一个粤语广东话𠮶𡃁𨋢𠹺𧕴")

// Realtime ASR streams text/stash previews that can end inside a multi-byte
// character and regenerate it whole in the completed transcript ("全新\uFFFD嘅").
// No emitted event may carry U+FFFD or invalid UTF-8, previews remain prefixes
// of the final text, and completed transcripts preserve every real character.
func TestSourceNormalizerNeverEmitsCutRunes(t *testing.T) {
	rng := rand.New(rand.NewSource(20261211))
	drawRunes := func(minLen, maxLen int) string {
		n := minLen + rng.Intn(maxLen-minLen+1)
		out := make([]rune, n)
		for i := range out {
			out[i] = cutRuneCantonese[rng.Intn(len(cutRuneCantonese))]
		}
		return string(out)
	}

	for iter := 0; iter < 200; iter++ {
		prior := ""
		if rng.Intn(2) == 1 {
			prior = drawRunes(1, 8) + "。"
		}
		text := drawRunes(1, 24)
		cut := 1 + rng.Intn(len(text))
		boundary := cut
		for boundary < len(text) && !utf8.RuneStart(text[boundary]) {
			boundary--
		}
		torn := ""
		if cut != boundary {
			torn = strings.Repeat("\uFFFD", 1+rng.Intn(cut-boundary))
		}

		previewText, stash := text[:boundary]+torn, ""
		if rng.Intn(2) == 1 {
			runes := []rune(text[:boundary])
			split := len(string(runes[:rng.Intn(len(runes)+1)]))
			previewText, stash = text[:split], text[split:boundary]+torn
		}

		var frames []string
		if prior != "" {
			frames = append(frames, `{"type":"conversation.item.input_audio_transcription.completed","item_id":"i1","transcript":"`+prior+`"}`)
		}
		frames = append(frames,
			`{"type":"conversation.item.input_audio_transcription.text","item_id":"i2","text":"`+previewText+`","stash":"`+stash+`"}`,
			`{"type":"conversation.item.input_audio_transcription.completed","item_id":"i2","transcript":"`+text[:boundary]+torn+text[boundary:]+`"}`,
		)

		want := prior + text
		n := sourceNormalizer{}
		var final, finalSegment string
		for _, frame := range frames {
			var payload map[string]any
			if err := json.Unmarshal([]byte(frame), &payload); err != nil {
				t.Fatalf("iter %d frame %s: %v", iter, frame, err)
			}
			typeName, _ := payload["type"].(string)
			event, ok := n.normalize(typeName, payload)
			if !ok {
				continue
			}
			for _, field := range []string{event.Text, event.SegmentText, event.EpochText} {
				if !utf8.ValidString(field) || strings.ContainsRune(field, utf8.RuneError) {
					t.Fatalf("iter %d %s carries a cut rune: %q", iter, event.Type, field)
				}
			}
			switch event.Type {
			case "source_update":
				if !strings.HasPrefix(want, event.Text) {
					t.Fatalf("iter %d preview %q is not a prefix of %q", iter, event.Text, want)
				}
			case "source_done":
				final, finalSegment = event.Text, event.SegmentText
			}
		}
		if final != want || finalSegment != text {
			t.Fatalf("iter %d final = %q / %q, want %q / %q", iter, final, finalSegment, want, text)
		}
	}
}
