// Package openai connects the community backend to the OpenAI Realtime WebSocket API
// using a deployer-supplied API key (BYOK). It resamples 16 kHz community PCM16 input
// to 24 kHz PCM16 and normalizes OpenAI Realtime events onto core.Event.
package openai

import (
	"context"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/gorilla/websocket"

	"simultrans/core"
)

const (
	DefaultEndpoint        = "wss://api.openai.com/v1/realtime"
	DefaultModel           = "gpt-realtime"
	DefaultVoice           = "alloy"
	DefaultTranscribeModel = "gpt-4o-mini-transcribe"
	inputSampleRate        = 16000
	realtimeSampleRate     = 24000
	minCommitSamples       = realtimeSampleRate / 10 // 100ms minimum buffer required by OpenAI Realtime commit
)

var allowedVoices = map[string]bool{
	"alloy":   true,
	"ash":     true,
	"ballad":  true,
	"coral":   true,
	"echo":    true,
	"sage":    true,
	"shimmer": true,
	"verse":   true,
	"marin":   true,
	"cedar":   true,
}

var languageDisplayNames = map[string]string{
	"zh":  "Chinese (Simplified)",
	"en":  "English",
	"ja":  "Japanese",
	"ko":  "Korean",
	"de":  "German",
	"fr":  "French",
	"ru":  "Russian",
	"pt":  "Portuguese",
	"es":  "Spanish",
	"it":  "Italian",
	"ar":  "Arabic",
	"id":  "Indonesian",
	"vi":  "Vietnamese",
	"th":  "Thai",
	"ms":  "Malay",
	"ur":  "Urdu",
	"tr":  "Turkish",
	"sw":  "Swahili",
	"nl":  "Dutch",
	"sv":  "Swedish",
	"da":  "Danish",
	"yue": "Cantonese",
}

// Adapter implements core.Provider for OpenAI Realtime WebSocket sessions.
type Adapter struct {
	APIKey          string
	Endpoint        string
	Model           string
	Voice           string
	TranscribeModel string
	Dialer          *websocket.Dialer
}

func (a Adapter) Name() string { return "openai" }

func (a Adapter) Ready() bool {
	return strings.TrimSpace(a.APIKey) != ""
}

func (a Adapter) effectiveModel() string {
	if model := strings.TrimSpace(a.Model); model != "" {
		return model
	}
	return DefaultModel
}

func (a Adapter) effectiveVoice(requested string) string {
	for _, candidate := range []string{strings.TrimSpace(requested), strings.TrimSpace(a.Voice)} {
		lower := strings.ToLower(candidate)
		if allowedVoices[lower] {
			return lower
		}
	}
	return DefaultVoice
}

func (a Adapter) effectiveTranscribeModel() string {
	if model := strings.TrimSpace(a.TranscribeModel); model != "" {
		return model
	}
	return DefaultTranscribeModel
}

func (a Adapter) endpointURL() (string, error) {
	raw := strings.TrimSpace(a.Endpoint)
	if raw == "" {
		raw = DefaultEndpoint
	}
	parsed, err := url.Parse(raw)
	if err != nil || parsed.Host == "" || (parsed.Scheme != "wss" && parsed.Scheme != "ws") {
		return "", errors.New("invalid OPENAI_REALTIME_URL")
	}
	query := parsed.Query()
	if query.Get("model") == "" {
		query.Set("model", a.effectiveModel())
		parsed.RawQuery = query.Encode()
	}
	return parsed.String(), nil
}

func (a Adapter) Run(ctx context.Context, config core.SessionConfig, audio <-chan []byte, events chan<- core.Event) error {
	if !a.Ready() {
		return errors.New("OPENAI_API_KEY is not configured")
	}
	endpoint, err := a.endpointURL()
	if err != nil {
		return err
	}
	dialer := a.Dialer
	if dialer == nil {
		dialer = &websocket.Dialer{Proxy: http.ProxyFromEnvironment, HandshakeTimeout: 20 * time.Second}
	}
	header := http.Header{"Authorization": []string{"Bearer " + strings.TrimSpace(a.APIKey)}}
	conn, resp, err := dialer.DialContext(ctx, endpoint, header)
	if err != nil {
		if resp != nil {
			return fmt.Errorf("OpenAI Realtime handshake rejected (HTTP %d): %w", resp.StatusCode, err)
		}
		return fmt.Errorf("OpenAI Realtime connection failed: %w", err)
	}
	defer conn.Close()
	conn.SetReadLimit(16 << 20)

	runCtx, cancel := context.WithCancel(ctx)
	defer cancel()
	go func() {
		<-runCtx.Done()
		_ = conn.Close()
	}()

	var writeMu sync.Mutex
	writeJSON := func(payload any) error {
		writeMu.Lock()
		defer writeMu.Unlock()
		_ = conn.SetWriteDeadline(time.Now().Add(20 * time.Second))
		return conn.WriteJSON(payload)
	}

	if err := writeJSON(a.sessionUpdatePayload(config)); err != nil {
		return fmt.Errorf("send OpenAI session.update: %w", err)
	}
	if err := emitEvent(runCtx, events, core.Event{Type: "state", State: "connected"}); err != nil {
		return err
	}
	if !config.TextOnly {
		if err := emitEvent(runCtx, events, core.Event{Type: "audio_config", SampleRate: realtimeSampleRate}); err != nil {
			return err
		}
	}

	state := newSessionTracker()
	readDone := make(chan error, 1)
	go func() {
		readDone <- a.readEvents(runCtx, conn, events, state)
	}()

	resampler := newPCM16Resampler16To24()
	var uncommittedSamples int

	for {
		select {
		case <-runCtx.Done():
			return runCtx.Err()
		case err := <-readDone:
			return err
		case chunk, ok := <-audio:
			if !ok {
				return a.finishSession(runCtx, writeJSON, events, state, readDone, uncommittedSamples)
			}
			if len(chunk) == 0 {
				continue
			}
			if len(chunk)%2 != 0 {
				return errors.New("invalid PCM16 frame: odd byte length")
			}
			resampled := resampler.Process(chunk)
			if len(resampled) == 0 {
				continue
			}
			if err := writeJSON(map[string]any{
				"type":  "input_audio_buffer.append",
				"audio": base64.StdEncoding.EncodeToString(resampled),
			}); err != nil {
				return fmt.Errorf("send OpenAI audio chunk: %w", err)
			}
			uncommittedSamples += len(resampled) / 2
			if state.consumeServerCommitted() {
				uncommittedSamples = 0
			}
		}
	}
}

func (a Adapter) finishSession(
	ctx context.Context,
	writeJSON func(any) error,
	events chan<- core.Event,
	state *sessionTracker,
	readDone <-chan error,
	uncommittedSamples int,
) error {
	state.markFinishing()
	if state.consumeServerCommitted() {
		uncommittedSamples = 0
	}
	if uncommittedSamples >= minCommitSamples {
		if err := writeJSON(map[string]any{"type": "input_audio_buffer.commit"}); err != nil {
			return fmt.Errorf("commit OpenAI audio buffer: %w", err)
		}
		if !state.isResponseActive() {
			state.expectResponse()
			if err := writeJSON(map[string]any{"type": "response.create"}); err != nil {
				return fmt.Errorf("request final OpenAI response: %w", err)
			}
		}
	}

	// Wait for any in-flight or just-requested response to finish, then allow a brief drain
	// window for late input_audio_transcription.completed events before closing cleanly.
	timeout := time.NewTimer(45 * time.Second)
	defer timeout.Stop()
	for !state.isIdle() {
		select {
		case err := <-readDone:
			return err
		case <-ctx.Done():
			return ctx.Err()
		case <-timeout.C:
			return errors.New("OpenAI Realtime completion timed out")
		case <-state.notify():
		}
	}

	if err := emitEvent(ctx, events, core.Event{Type: "state", State: "finished"}); err != nil {
		return err
	}
	return nil
}

func (a Adapter) sessionUpdatePayload(config core.SessionConfig) map[string]any {
	sourceLang := languageOr(config.SourceLanguage, "en")
	targetLang := languageOr(config.TargetLanguage, "zh")

	inputAudio := map[string]any{
		"format": map[string]any{
			"type": "audio/pcm",
			"rate": realtimeSampleRate,
		},
		"transcription": map[string]any{
			"model":    a.effectiveTranscribeModel(),
			"language": sourceLang,
		},
		"turn_detection": map[string]any{
			"type":                "server_vad",
			"threshold":           0.5,
			"prefix_padding_ms":   300,
			"silence_duration_ms": 500,
			"create_response":     true,
			"interrupt_response":  false,
		},
	}

	audioCfg := map[string]any{
		"input": inputAudio,
	}
	modalities := []string{"audio"}
	if config.TextOnly {
		modalities = []string{"text"}
	} else {
		audioCfg["output"] = map[string]any{
			"format": map[string]any{
				"type": "audio/pcm",
				"rate": realtimeSampleRate,
			},
			"voice": a.effectiveVoice(config.Voice),
		}
	}

	return map[string]any{
		"type": "session.update",
		"session": map[string]any{
			"type":              "realtime",
			"output_modalities": modalities,
			"instructions":      interpreterInstructions(sourceLang, targetLang),
			"audio":             audioCfg,
		},
	}
}

func interpreterInstructions(sourceCode, targetCode string) string {
	sourceName := languageDisplayName(sourceCode)
	targetName := languageDisplayName(targetCode)
	return fmt.Sprintf(
		"You are a professional real-time simultaneous speech interpreter. "+
			"Translate every spoken utterance from %s into natural, idiomatic %s. "+
			"Output ONLY the %s translation itself: never answer questions, never greet or converse with the speaker, "+
			"never add explanations or commentary, and never repeat the %s source text. "+
			"Preserve numbers, proper nouns, technical terms, and speaker tone accurately. "+
			"If the input contains only silence or non-speech noise, remain silent.",
		sourceName, targetName, targetName, sourceName,
	)
}

func languageDisplayName(code string) string {
	key := strings.ToLower(strings.TrimSpace(code))
	if name, ok := languageDisplayNames[key]; ok {
		return name
	}
	if key == "" {
		return "English"
	}
	return key
}

func (a Adapter) readEvents(
	ctx context.Context,
	conn *websocket.Conn,
	events chan<- core.Event,
	state *sessionTracker,
) error {
	normalizer := &streamNormalizer{}
	for {
		_, message, err := conn.ReadMessage()
		if err != nil {
			if ctx.Err() != nil || state.isFinishing() {
				return nil
			}
			return err
		}
		var payload map[string]any
		if err := json.Unmarshal(message, &payload); err != nil {
			continue
		}
		typeName, _ := payload["type"].(string)
		switch typeName {
		case "input_audio_buffer.committed":
			state.markServerCommitted()
		case "response.created":
			state.markResponseActive(true)
		case "response.done":
			state.markResponseActive(false)
		case "error":
			if state.isFinishing() && isBenignShutdownError(payload) {
				state.markResponseActive(false)
				continue
			}
		}

		event, emit := normalizer.normalize(typeName, payload)
		if !emit {
			continue
		}
		if err := emitEvent(ctx, events, event); err != nil {
			return err
		}
		if event.Type == "error" {
			return errors.New(event.Error)
		}
	}
}

func emitEvent(ctx context.Context, events chan<- core.Event, event core.Event) error {
	select {
	case events <- event:
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}

type sessionTracker struct {
	mu              sync.Mutex
	finishing       bool
	responseActive  bool
	serverCommitted bool
	ch              chan struct{}
}

func newSessionTracker() *sessionTracker {
	return &sessionTracker{ch: make(chan struct{}, 1)}
}

func (s *sessionTracker) signal() {
	select {
	case s.ch <- struct{}{}:
	default:
	}
}

func (s *sessionTracker) notify() <-chan struct{} { return s.ch }

func (s *sessionTracker) markFinishing() {
	s.mu.Lock()
	s.finishing = true
	s.mu.Unlock()
	s.signal()
}

func (s *sessionTracker) isFinishing() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.finishing
}

func (s *sessionTracker) markServerCommitted() {
	s.mu.Lock()
	s.serverCommitted = true
	s.mu.Unlock()
}

func (s *sessionTracker) consumeServerCommitted() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	was := s.serverCommitted
	s.serverCommitted = false
	return was
}

func (s *sessionTracker) expectResponse() {
	s.mu.Lock()
	s.responseActive = true
	s.mu.Unlock()
}

func (s *sessionTracker) markResponseActive(active bool) {
	s.mu.Lock()
	s.responseActive = active
	s.mu.Unlock()
	s.signal()
}

func (s *sessionTracker) isResponseActive() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.responseActive
}

func (s *sessionTracker) isIdle() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return !s.responseActive
}

type streamNormalizer struct {
	sourceCommitted      string
	sourceDraft          string
	translationCommitted string
	translationDraft     string
}

func (n *streamNormalizer) normalize(typeName string, payload map[string]any) (core.Event, bool) {
	switch typeName {
	case "session.updated":
		return core.Event{Type: "state", State: "ready", VoiceMode: "default"}, true

	case "conversation.item.input_audio_transcription.delta":
		delta := firstString(payload, "delta")
		if delta == "" {
			return core.Event{}, false
		}
		n.sourceDraft += delta
		return core.Event{
			Type: "source_update",
			Text: joinTranscript(n.sourceCommitted, n.sourceDraft),
		}, true

	case "conversation.item.input_audio_transcription.completed":
		raw := firstString(payload, "transcript", "text")
		n.sourceDraft = ""
		previous := n.sourceCommitted
		n.sourceCommitted = appendTranscript(previous, raw)
		return core.Event{
			Type:        "source_done",
			Text:        n.sourceCommitted,
			SegmentID:   firstString(payload, "item_id"),
			SegmentText: committedTranscriptPart(previous, n.sourceCommitted, raw),
		}, n.sourceCommitted != ""

	case "response.output_audio_transcript.delta", "response.audio_transcript.delta",
		"response.output_text.delta", "response.text.delta":
		delta := firstString(payload, "delta")
		if delta == "" {
			return core.Event{}, false
		}
		n.translationDraft += delta
		return core.Event{
			Type: "translation_update",
			Text: joinTranscript(n.translationCommitted, n.translationDraft),
		}, true

	case "response.output_audio_transcript.done", "response.audio_transcript.done",
		"response.output_text.done", "response.text.done":
		raw := firstString(payload, "transcript", "text")
		if strings.TrimSpace(raw) == "" {
			raw = n.translationDraft
		}
		n.translationDraft = ""
		previous := n.translationCommitted
		n.translationCommitted = appendTranscript(previous, raw)
		return core.Event{
			Type:        "translation_done",
			Text:        n.translationCommitted,
			SegmentID:   firstString(payload, "item_id", "response_id"),
			SegmentText: committedTranscriptPart(previous, n.translationCommitted, raw),
		}, n.translationCommitted != ""

	case "response.output_audio.delta", "response.audio.delta":
		audio := firstString(payload, "delta", "audio")
		if audio == "" {
			return core.Event{}, false
		}
		return core.Event{
			Type:            "audio",
			Audio:           audio,
			SegmentID:       firstString(payload, "item_id", "response_id"),
			AudioDurationMs: pcm16Base64DurationMs(audio, realtimeSampleRate),
		}, true

	case "error":
		return core.Event{Type: "error", Error: errorMessage(payload)}, true

	default:
		return core.Event{}, false
	}
}

// pcm16Resampler16To24 continuously upsamples 16 kHz mono signed 16-bit LE PCM
// to 24 kHz mono PCM16 (exact 3:2 ratio) without boundary clicks across chunks.
type pcm16Resampler16To24 struct {
	hasPrev bool
	prev    int16
	odd     bool // tracks phase across odd-sample chunk boundaries
}

func newPCM16Resampler16To24() *pcm16Resampler16To24 {
	return &pcm16Resampler16To24{}
}

func (r *pcm16Resampler16To24) Process(in []byte) []byte {
	n := len(in) / 2
	if n == 0 {
		return nil
	}
	samples := make([]int16, n)
	for i := 0; i < n; i++ {
		samples[i] = int16(binary.LittleEndian.Uint16(in[i*2:]))
	}

	// Capacity: at most ceil(n * 3 / 2) + 1 output samples.
	out := make([]byte, 0, (n*3/2+2)*2)
	writeSample := func(v float64) {
		rounded := int(math.Round(v))
		if rounded > math.MaxInt16 {
			rounded = math.MaxInt16
		} else if rounded < math.MinInt16 {
			rounded = math.MinInt16
		}
		var buf [2]byte
		binary.LittleEndian.PutUint16(buf[:], uint16(int16(rounded)))
		out = append(out, buf[:]...)
	}

	idx := 0
	if r.odd {
		r.odd = false
		combined := make([]int16, 0, n+1)
		combined = append(combined, r.prev)
		combined = append(combined, samples...)
		samples = combined
		n = len(samples)
	}

	for idx+1 < n {
		s0 := float64(samples[idx])
		s1 := float64(samples[idx+1])
		s2 := s1
		if idx+2 < n {
			s2 = float64(samples[idx+2])
		}
		// Exact 3:2 linear interpolation at input positions 0, 2/3, 4/3:
		writeSample(s0)
		writeSample((s0 + 2*s1) / 3.0)
		writeSample((2*s1 + s2) / 3.0)
		idx += 2
	}
	if idx < n {
		r.prev = samples[idx]
		r.hasPrev = true
		r.odd = true
	} else {
		r.prev = samples[n-1]
		r.hasPrev = true
		r.odd = false
	}
	return out
}

func isBenignShutdownError(payload map[string]any) bool {
	if nested, ok := payload["error"].(map[string]any); ok {
		code := strings.ToLower(firstString(nested, "code"))
		if code == "input_audio_buffer_commit_empty" || code == "conversation_already_has_active_response" {
			return true
		}
	}
	msg := strings.ToLower(errorMessage(payload))
	return strings.Contains(msg, "buffer too small") || strings.Contains(msg, "commit_empty")
}

func pcm16Base64DurationMs(encoded string, sampleRate int) *float64 {
	decoded, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil || sampleRate <= 0 || len(decoded)%2 != 0 {
		return nil
	}
	duration := float64(len(decoded)) * 1000 / float64(sampleRate*2)
	return &duration
}

func appendTranscript(committed, next string) string {
	committed = strings.TrimSpace(committed)
	next = strings.TrimSpace(next)
	if next == "" || committed == next || strings.HasSuffix(committed, next) {
		return committed
	}
	if strings.HasPrefix(next, committed) {
		return next
	}
	return joinTranscript(committed, next)
}

func committedTranscriptPart(previous, accumulated, raw string) string {
	previous = strings.TrimSpace(previous)
	accumulated = strings.TrimSpace(accumulated)
	raw = strings.TrimSpace(raw)
	if previous == "" {
		return accumulated
	}
	if accumulated == previous {
		return ""
	}
	if strings.HasPrefix(accumulated, previous) {
		return strings.TrimSpace(strings.TrimPrefix(accumulated, previous))
	}
	return raw
}

func joinTranscript(left, right string) string {
	left = strings.TrimSpace(left)
	right = strings.TrimSpace(right)
	if left == "" {
		return right
	}
	if right == "" {
		return left
	}
	last, _ := utf8.DecodeLastRuneInString(left)
	first, _ := utf8.DecodeRuneInString(right)
	if unicode.Is(unicode.Han, last) || unicode.Is(unicode.Han, first) || strings.ContainsRune("。！？；", last) {
		return left + right
	}
	return left + " " + right
}

func firstString(payload map[string]any, keys ...string) string {
	for _, key := range keys {
		if value, ok := payload[key].(string); ok && value != "" {
			return value
		}
	}
	return ""
}

func errorMessage(payload map[string]any) string {
	if message := firstString(payload, "message", "error"); message != "" {
		return message
	}
	if nested, ok := payload["error"].(map[string]any); ok {
		if message := firstString(nested, "message", "code"); message != "" {
			return message
		}
	}
	encoded, _ := json.Marshal(payload)
	return string(encoded)
}

func languageOr(value, fallback string) string {
	if strings.TrimSpace(value) == "" {
		return fallback
	}
	return strings.TrimSpace(value)
}
