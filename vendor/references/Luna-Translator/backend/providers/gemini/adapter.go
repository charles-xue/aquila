// Package gemini connects the community backend to the Google Gemini Live API
// (BidiGenerateContent WebSocket) using a deployer-supplied API key (BYOK). It streams
// 16 kHz PCM16 input directly to the speech-to-speech translation model and normalizes
// transcription, translation and 24 kHz PCM16 audio output onto core.Event.
package gemini

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/gorilla/websocket"

	"simultrans/core"
)

const (
	DefaultEndpoint    = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
	DefaultModel       = "gemini-4-live-translate"
	outputSampleRate   = 24000
	inputMimeType      = "audio/pcm;rate=16000"
	setupTimeout       = 20 * time.Second
	drainIdleTimeout   = 3 * time.Second
	drainGraceTimeout  = 8 * time.Second
	drainMaxTimeout    = 30 * time.Second
	maxVoiceNameLength = 64
)

var voiceName = regexp.MustCompile(`^[A-Za-z0-9_-]+$`)

// languageCodes maps Luna language codes to the BCP-47 codes accepted by Gemini Live
// translation. Codes not listed here are passed through unchanged.
var languageCodes = map[string]string{
	"zh": "zh-Hans",
	"pt": "pt-BR",
}

// Adapter implements core.Provider for Gemini Live API translation sessions.
type Adapter struct {
	APIKey   string
	Endpoint string
	Model    string
	// Voice optionally selects a preset voice; empty keeps Gemini's instant voice replication.
	Voice  string
	Dialer *websocket.Dialer
	// Optional timeout overrides (zero keeps the production defaults); used by tests.
	SetupTimeout     time.Duration
	DrainIdleTimeout time.Duration
	// DrainGraceTimeout is the longer first-response wait used when input was sent after the last turn ended.
	DrainGraceTimeout time.Duration
	DrainMaxTimeout   time.Duration
}

func orDefault(v, def time.Duration) time.Duration {
	if v > 0 {
		return v
	}
	return def
}

func (a Adapter) Name() string { return "gemini" }

func (a Adapter) Ready() bool {
	return strings.TrimSpace(a.APIKey) != ""
}

func (a Adapter) effectiveModel() string {
	model := strings.TrimPrefix(strings.TrimSpace(a.Model), "models/")
	if model == "" {
		return DefaultModel
	}
	return model
}

// validateVoice rejects a configured-but-malformed voice name instead of silently
// falling back to voice replication.
func (a Adapter) validateVoice() error {
	if strings.TrimSpace(a.Voice) != "" && a.effectiveVoice() == "" {
		return errors.New("invalid GEMINI_LIVE_VOICE")
	}
	return nil
}

func (a Adapter) effectiveVoice() string {
	voice := strings.TrimSpace(a.Voice)
	if len(voice) > maxVoiceNameLength || !voiceName.MatchString(voice) {
		return ""
	}
	return voice
}

func (a Adapter) endpointURL() (string, error) {
	raw := strings.TrimSpace(a.Endpoint)
	if raw == "" {
		raw = DefaultEndpoint
	}
	parsed, err := url.Parse(raw)
	if err != nil || parsed.Host == "" || (parsed.Scheme != "wss" && parsed.Scheme != "ws") {
		return "", errors.New("invalid GEMINI_LIVE_URL")
	}
	// The API key travels in the query string, so cleartext ws:// is limited to loopback.
	if parsed.Scheme == "ws" && !isLoopbackHost(parsed.Hostname()) {
		return "", errors.New("invalid GEMINI_LIVE_URL: ws:// is only allowed for loopback hosts")
	}
	query := parsed.Query()
	query.Set("key", strings.TrimSpace(a.APIKey))
	parsed.RawQuery = query.Encode()
	return parsed.String(), nil
}

func isLoopbackHost(host string) bool {
	if strings.EqualFold(host, "localhost") {
		return true
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}

// redact removes the API key (raw and URL-encoded) from upstream-supplied text.
func (a Adapter) redact(text string) string {
	key := strings.TrimSpace(a.APIKey)
	if key == "" {
		return text
	}
	text = strings.ReplaceAll(text, key, "[redacted]")
	return strings.ReplaceAll(text, url.QueryEscape(key), "[redacted]")
}

// targetLanguageCode converts a Luna language code to the code Gemini expects.
func targetLanguageCode(code string) string {
	key := strings.TrimSpace(code)
	if mapped, ok := languageCodes[strings.ToLower(key)]; ok {
		return mapped
	}
	if key == "" {
		return "zh-Hans"
	}
	return key
}

func (a Adapter) setupPayload(config core.SessionConfig) map[string]any {
	generation := map[string]any{
		"responseModalities": []string{"AUDIO"},
		"translationConfig": map[string]any{
			"targetLanguageCode": targetLanguageCode(config.TargetLanguage),
			"echoTargetLanguage": false,
		},
	}
	if voice := a.effectiveVoice(); voice != "" {
		generation["speechConfig"] = map[string]any{
			"voiceConfig": map[string]any{
				"prebuiltVoiceConfig": map[string]any{"voiceName": voice},
			},
		}
	}
	return map[string]any{
		"setup": map[string]any{
			"model":                    "models/" + a.effectiveModel(),
			"generationConfig":         generation,
			"inputAudioTranscription":  map[string]any{},
			"outputAudioTranscription": map[string]any{},
		},
	}
}

func (a Adapter) Run(ctx context.Context, config core.SessionConfig, audio <-chan []byte, events chan<- core.Event) error {
	if !a.Ready() {
		return errors.New("GEMINI_API_KEY is not configured")
	}
	if err := a.validateVoice(); err != nil {
		return err
	}
	endpoint, err := a.endpointURL()
	if err != nil {
		return err
	}
	dialer := a.Dialer
	if dialer == nil {
		dialer = &websocket.Dialer{Proxy: http.ProxyFromEnvironment, HandshakeTimeout: 20 * time.Second}
	}
	conn, resp, err := dialer.DialContext(ctx, endpoint, nil)
	if err != nil {
		// Never include the dial error text verbatim: it may echo the key-bearing URL.
		if resp != nil {
			if resp.Body != nil {
				_ = resp.Body.Close()
			}
			return fmt.Errorf("Gemini Live handshake rejected (HTTP %d)", resp.StatusCode)
		}
		return errors.New("Gemini Live connection failed")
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

	if err := writeJSON(a.setupPayload(config)); err != nil {
		return errors.New("send Gemini Live setup failed")
	}
	if err := emitEvent(runCtx, events, core.Event{Type: "state", State: "connected"}); err != nil {
		return err
	}

	state := newSessionTracker()
	readDone := make(chan error, 1)
	readerExited := make(chan struct{})
	go func() {
		defer close(readerExited)
		readDone <- a.readEvents(runCtx, conn, events, state, config.TextOnly)
	}()
	// The reader must be gone before Run returns: the caller may close `events` right after.
	defer func() {
		cancel()
		_ = conn.Close()
		<-readerExited
	}()

	// Audio must not be sent before the server confirms the setup.
	setupTimer := time.NewTimer(orDefault(a.SetupTimeout, setupTimeout))
	defer setupTimer.Stop()
	select {
	case <-runCtx.Done():
		return runCtx.Err()
	case err := <-readDone:
		if err == nil {
			err = errors.New("Gemini Live closed the connection before setup completed")
		}
		return err
	case <-setupTimer.C:
		return errors.New("Gemini Live setup timed out")
	case <-state.setup:
	}

	for {
		select {
		case <-runCtx.Done():
			return runCtx.Err()
		case err := <-readDone:
			return err
		case chunk, ok := <-audio:
			if !ok {
				return a.finishSession(runCtx, writeJSON, conn.Close, events, state, readDone)
			}
			if len(chunk) == 0 {
				continue
			}
			if len(chunk)%2 != 0 {
				return errors.New("invalid PCM16 frame: odd byte length")
			}
			state.audioSent()
			if err := writeJSON(map[string]any{
				"realtimeInput": map[string]any{
					"audio": map[string]any{
						"mimeType": inputMimeType,
						"data":     base64.StdEncoding.EncodeToString(chunk),
					},
				},
			}); err != nil {
				return writeFailure(readDone, "send Gemini Live audio chunk failed")
			}
		}
	}
}

// finishSession signals the end of input, then drains until the server has gone quiet with
// no generation in flight. A generation that never completes within the bounded timeout is
// reported as an error rather than a clean finish, and so is an abnormal connection close.
func (a Adapter) finishSession(
	ctx context.Context,
	writeJSON func(any) error,
	closeConn func() error,
	events chan<- core.Event,
	state *sessionTracker,
	readDone <-chan error,
) error {
	state.markFinishing()
	if err := writeJSON(map[string]any{"realtimeInput": map[string]any{"audioStreamEnd": true}}); err != nil {
		return writeFailure(readDone, "send Gemini Live audioStreamEnd failed")
	}

	idleTimeout := orDefault(a.DrainIdleTimeout, drainIdleTimeout)
	maxTimer := time.NewTimer(orDefault(a.DrainMaxTimeout, drainMaxTimeout))
	defer maxTimer.Stop()
	graceTimeout := orDefault(a.DrainGraceTimeout, drainGraceTimeout)
	// Audio sent after the last finished turn may still be waiting for its first response,
	// so wait longer before treating the session as idle; a silent speaker keeps the short window.
	idleFor := func() time.Duration {
		if state.isAwaiting() && !state.isPending() {
			return max(idleTimeout, graceTimeout)
		}
		return idleTimeout
	}
	idle := time.NewTimer(idleFor())
	defer idle.Stop()
	serverClosed := false
drain:
	for {
		select {
		case err := <-readDone:
			if err != nil {
				return err
			}
			serverClosed = true // clean close; the reader already flushed pending text
			break drain
		case <-ctx.Done():
			return ctx.Err()
		case <-maxTimer.C:
			if state.isPending() {
				return errors.New("Gemini Live completion timed out")
			}
			break drain
		case <-idle.C:
			if state.isPending() {
				idle.Reset(idleFor())
				continue
			}
			break drain
		case <-state.activity:
			if !idle.Stop() {
				select {
				case <-idle.C:
				default:
				}
			}
			idle.Reset(idleFor())
		}
	}
	if !serverClosed {
		// Stop the reader deliberately so it can flush the remaining drafts, then wait for it.
		state.markClosing()
		_ = closeConn()
		if err := <-readDone; err != nil {
			return err
		}
	}
	return emitEvent(ctx, events, core.Event{Type: "state", State: "finished"})
}

func (a Adapter) readEvents(
	ctx context.Context,
	conn *websocket.Conn,
	events chan<- core.Event,
	state *sessionTracker,
	textOnly bool,
) error {
	normalizer := &streamNormalizer{textOnly: textOnly}
	for {
		_, message, err := conn.ReadMessage()
		if err != nil {
			if ctx.Err() != nil {
				return ctx.Err()
			}
			if state.isClosing() || (state.isFinishing() && isCleanClose(err)) {
				// Also for deliberate closes (drain timeout): a generation cut short is never a clean finish.
				incomplete := normalizer.pending
				for _, event := range normalizer.flush() {
					if err := emitEvent(ctx, events, event); err != nil {
						return err
					}
				}
				if incomplete {
					// A normal close mid-generation is truncated output, not a successful finish.
					return errors.New("Gemini Live closed before the generation completed")
				}
				return nil
			}
			var closeErr *websocket.CloseError
			if errors.As(err, &closeErr) && closeErr.Text != "" {
				return fmt.Errorf("Gemini Live closed the session (%d): %s", closeErr.Code, a.redact(closeErr.Text))
			}
			return errors.New("Gemini Live connection lost")
		}
		var payload map[string]any
		if err := json.Unmarshal(message, &payload); err != nil {
			// Dropping an unparseable frame could hide lost content; the error carries no payload text.
			return errors.New("Gemini Live protocol error: malformed message")
		}
		if goAway, ok := payload["goAway"].(map[string]any); ok {
			// Session resumption/reconnection is out of scope (as for OpenAI); the server
			// closes shortly after and that close is reported as a terminal error.
			log.Printf("Gemini Live goAway received (timeLeft=%q)", a.redact(fmt.Sprint(goAway["timeLeft"])))
		}
		if errPayload, ok := payload["error"]; ok && errPayload != nil {
			// Returned (not emitted) so the relay reports the failure exactly once.
			return errors.New(a.redact(errorMessage(payload)))
		}
		out := normalizer.normalize(payload)
		// Publish the generation state before emitting: emit may block on backpressure, and the
		// drain must not see "idle" while the normalizer already holds a partial generation.
		boundary := false
		if content, _ := payload["serverContent"].(map[string]any); content != nil {
			for _, key := range []string{"turnComplete", "interrupted"} {
				if done, _ := content[key].(bool); done {
					boundary = true
				}
			}
		}
		state.publish(normalizer.pending, boundary)
		if _, ok := payload["setupComplete"]; ok {
			state.markSetup()
		}
		state.touch()
		for _, event := range out {
			if err := emitEvent(ctx, events, event); err != nil {
				return err
			}
		}
	}
}

// writeFailure prefers a real error already reported by the reader (e.g. quota or auth)
// over the generic write error: the server usually closes right after sending it.
func writeFailure(readDone <-chan error, generic string) error {
	select {
	case err := <-readDone:
		if err != nil && !errors.Is(err, context.Canceled) {
			return err
		}
	case <-time.After(250 * time.Millisecond):
	}
	return errors.New(generic)
}

func isCleanClose(err error) bool {
	return websocket.IsCloseError(err, websocket.CloseNormalClosure, websocket.CloseGoingAway)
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
	mu        sync.Mutex
	finishing bool
	closing   bool
	pending   bool
	awaiting  bool // input audio may still be waiting for its first response
	audioSeq  int  // audio chunks sent so far
	genBase   int  // audioSeq when the current generation (or last turn boundary) began
	setupOnce sync.Once
	setup     chan struct{}
	activity  chan struct{}
}

func newSessionTracker() *sessionTracker {
	return &sessionTracker{
		setup:    make(chan struct{}),
		activity: make(chan struct{}, 1),
	}
}

func (s *sessionTracker) markSetup() { s.setupOnce.Do(func() { close(s.setup) }) }

func (s *sessionTracker) touch() {
	select {
	case s.activity <- struct{}{}:
	default:
	}
}

func (s *sessionTracker) markFinishing() { s.set(func() { s.finishing = true }) }

// markClosing records that Run itself is about to close the connection after a drain.
func (s *sessionTracker) markClosing() { s.set(func() { s.closing = true }) }

// audioSent records input audio that may still be waiting for its response.
func (s *sessionTracker) audioSent() {
	s.set(func() { s.audioSeq++; s.awaiting = true })
}

// publish records the generation state after a server message. awaiting is cleared at a turn
// boundary only if no audio was sent since the generation began; audio sent while a turn was
// still being generated (overlapping turns) keeps the first-response grace.
func (s *sessionTracker) publish(pending, boundary bool) {
	s.set(func() {
		if pending && !s.pending {
			s.genBase = s.audioSeq
		}
		s.pending = pending
		if boundary {
			s.awaiting = s.audioSeq > s.genBase
			s.genBase = s.audioSeq
		}
	})
}

func (s *sessionTracker) isAwaiting() bool { return s.get(func() bool { return s.awaiting }) }

func (s *sessionTracker) set(f func()) {
	s.mu.Lock()
	f()
	s.mu.Unlock()
}

func (s *sessionTracker) isFinishing() bool { return s.get(func() bool { return s.finishing }) }
func (s *sessionTracker) isClosing() bool   { return s.get(func() bool { return s.closing }) }

// isPending reports whether a generation is in flight (output seen, turn not yet complete).
func (s *sessionTracker) isPending() bool { return s.get(func() bool { return s.pending }) }

func (s *sessionTracker) get(f func() bool) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return f()
}

// streamNormalizer accumulates Gemini transcription chunks per turn and maps server
// messages onto core.Event values.
type streamNormalizer struct {
	textOnly             bool
	pending              bool // output generation in flight (cleared by turnComplete/interrupted)
	segmentUsed          bool // current segment has audio or text, so it must not be skipped
	interrupted          bool // segment was interrupted; its ID is kept until turnComplete or the next generation
	segment              int
	sourceCommitted      string
	sourceDraft          string
	translationCommitted string
	translationDraft     string
}

func (n *streamNormalizer) normalize(payload map[string]any) []core.Event {
	var out []core.Event
	if _, ok := payload["setupComplete"]; ok {
		out = append(out, core.Event{Type: "state", State: "ready", VoiceMode: "default"})
		if !n.textOnly {
			// Published before the setup gate opens so clients see a stable ready/audio_config order.
			out = append(out, core.Event{Type: "audio_config", SampleRate: outputSampleRate})
		}
	}
	content, _ := payload["serverContent"].(map[string]any)
	if content == nil {
		return out
	}

	if in, _ := content["inputTranscription"].(map[string]any); in != nil {
		if text := firstString(in, "text"); text != "" {
			n.sourceDraft += text
			n.segmentUsed = true
			out = append(out, core.Event{Type: "source_update", Text: joinTranscript(n.sourceCommitted, n.sourceDraft)})
		}
	}
	if tr, _ := content["outputTranscription"].(map[string]any); tr != nil {
		if text := firstString(tr, "text"); text != "" {
			n.startGeneration()
			n.translationDraft += text
			n.segmentUsed = true
			n.pending = true
			out = append(out, core.Event{Type: "translation_update", Text: joinTranscript(n.translationCommitted, n.translationDraft)})
		}
	}
	if turn, _ := content["modelTurn"].(map[string]any); turn != nil && !n.textOnly {
		parts, _ := turn["parts"].([]any)
		for _, rawPart := range parts {
			part, _ := rawPart.(map[string]any)
			inline, _ := part["inlineData"].(map[string]any)
			if inline == nil {
				continue
			}
			mime := strings.ToLower(firstString(inline, "mimeType"))
			data := firstString(inline, "data")
			if data == "" || (mime != "" && !strings.HasPrefix(mime, "audio/pcm")) {
				continue
			}
			n.startGeneration()
			n.segmentUsed = true
			n.pending = true
			out = append(out, core.Event{
				Type:            "audio",
				Audio:           data,
				SegmentID:       n.segmentID(),
				AudioDurationMs: pcm16Base64DurationMs(data, outputSampleRate),
			})
		}
	}
	// generationComplete is not a turn boundary: it precedes turnComplete, and late input
	// transcription may still arrive between the two. turnComplete closes the segment;
	// interrupted only commits the drafts and keeps the segment ID until the turn ends.
	if done, _ := content["turnComplete"].(bool); done {
		out = append(out, n.flush()...)
		n.pending = false
	} else if cut, _ := content["interrupted"].(bool); cut {
		// interrupted is normally followed by turnComplete, and late input transcription may
		// arrive in between: commit what exists but keep the segment ID until the turn ends.
		out = append(out, n.commitDrafts()...)
		n.pending = false
		n.interrupted = n.interrupted || n.segmentUsed
	}
	return out
}

func (n *streamNormalizer) segmentID() string { return "gemini-" + strconv.Itoa(n.segment) }

// startGeneration moves on to a new segment when output follows an interrupted one that
// never received its turnComplete.
func (n *streamNormalizer) startGeneration() {
	if n.interrupted {
		n.segment++
		n.segmentUsed, n.interrupted = false, false
	}
}

// flush commits the pending drafts and closes the current segment.
func (n *streamNormalizer) flush() []core.Event {
	out := n.commitDrafts()
	if n.segmentUsed || n.interrupted {
		n.segment++
		n.segmentUsed, n.interrupted = false, false
	}
	return out
}

// commitDrafts commits the pending source and translation drafts under the current segment ID.
func (n *streamNormalizer) commitDrafts() []core.Event {
	var out []core.Event
	if strings.TrimSpace(n.sourceDraft) != "" {
		segment := strings.TrimSpace(n.sourceDraft)
		n.sourceCommitted = joinTranscript(n.sourceCommitted, segment)
		out = append(out, core.Event{Type: "source_done", Text: n.sourceCommitted, SegmentID: n.segmentID(), SegmentText: segment})
	}
	if strings.TrimSpace(n.translationDraft) != "" {
		segment := strings.TrimSpace(n.translationDraft)
		n.translationCommitted = joinTranscript(n.translationCommitted, segment)
		out = append(out, core.Event{Type: "translation_done", Text: n.translationCommitted, SegmentID: n.segmentID(), SegmentText: segment})
	}
	n.sourceDraft, n.translationDraft = "", ""
	return out
}

func pcm16Base64DurationMs(encoded string, sampleRate int) *float64 {
	decoded, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil || sampleRate <= 0 || len(decoded)%2 != 0 {
		return nil
	}
	duration := float64(len(decoded)) * 1000 / float64(sampleRate*2)
	return &duration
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
	if isCJK(last) || isCJK(first) || strings.ContainsRune("。！？；", last) {
		return left + right
	}
	return left + " " + right
}

func isCJK(r rune) bool {
	return unicode.Is(unicode.Han, r) || unicode.Is(unicode.Hiragana, r) || unicode.Is(unicode.Katakana, r)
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
	if message, ok := payload["error"].(string); ok && message != "" {
		return message
	}
	if nested, ok := payload["error"].(map[string]any); ok {
		if message := firstString(nested, "message", "status"); message != "" {
			return message
		}
	}
	return "Gemini Live reported an error"
}
