package community

import (
	"crypto/subtle"
	_ "embed"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"simultrans/core"
	"strings"
	"sync"
	"time"

	"github.com/gorilla/websocket"
)

//go:embed overlay.html
var overlayHTML []byte

const (
	overlayReplayCap      = 12
	maxOverlaySubscribers = 32
	overlayCloseRevoked   = 4001
)

var errOverlayCapacity = errors.New("too many overlay subscribers")

// overlayEvent is the sanitized, read-only caption contract broadcast to
// OBS Browser Source and other passive caption displays. It intentionally
// excludes audio payloads, credentials, and internal provider errors.
type overlayEvent struct {
	Type            string   `json:"type"`
	SessionID       string   `json:"sessionId,omitempty"`
	SourceLanguage  string   `json:"sourceLanguage,omitempty"`
	TargetLanguage  string   `json:"targetLanguage,omitempty"`
	TargetLanguages []string `json:"targetLanguages,omitempty"`
	Text            string   `json:"text,omitempty"`
	SegmentID       string   `json:"segmentId,omitempty"`
	SegmentText     string   `json:"segmentText,omitempty"`
	State           string   `json:"state,omitempty"`
	Timestamp       string   `json:"timestamp,omitempty"`
}

func overlayEventFromCore(sessionID string, e core.Event) (overlayEvent, bool) {
	switch e.Type {
	case "source_delta", "source_update", "source_done",
		"translation_delta", "translation_update", "translation_done":
	default:
		return overlayEvent{}, false
	}
	if e.Type == "translation_delta" || e.Type == "source_delta" {
		// A delta is a token appended as it arrives; a lone " " is the space
		// between two words, so only an empty token carries nothing.
		if e.Text == "" && e.SegmentText == "" {
			return overlayEvent{}, false
		}
	} else if strings.TrimSpace(e.Text) == "" && strings.TrimSpace(e.SegmentText) == "" {
		return overlayEvent{}, false
	}
	return overlayEvent{
		Type:           e.Type,
		SessionID:      sessionID,
		TargetLanguage: e.TargetLanguage,
		Text:           e.Text,
		SegmentID:      e.SegmentID,
		SegmentText:    e.SegmentText,
		Timestamp:      time.Now().UTC().Format(time.RFC3339Nano),
	}, true
}

type overlaySub struct {
	lang      string
	ch        chan overlayEvent
	closed    chan struct{}
	closeOnce sync.Once
	revoked   bool
}

func (s *overlaySub) close(revoked bool) {
	s.closeOnce.Do(func() {
		s.revoked = revoked
		close(s.closed)
	})
}

func (s *overlaySub) accepts(ev overlayEvent) bool {
	if s.lang == "" {
		return true
	}
	if strings.HasPrefix(ev.Type, "translation_") && !strings.EqualFold(ev.TargetLanguage, s.lang) {
		return false
	}
	return true
}

type overlayHub struct {
	mu     sync.Mutex
	token  string
	subs   map[*overlaySub]struct{}
	recent []overlayEvent
}

func newOverlayHub() *overlayHub {
	return &overlayHub{subs: map[*overlaySub]struct{}{}}
}

func (h *overlayHub) status() (bool, string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.token != "", h.token
}

func (h *overlayHub) ensureToken(rotate bool) string {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.token == "" {
		h.token = "ov-" + randomID()
		return h.token
	}
	if !rotate {
		return h.token
	}
	h.token = "ov-" + randomID()
	h.closeAllLocked(true)
	return h.token
}

func (h *overlayHub) revoke() {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.token = ""
	h.recent = nil
	h.closeAllLocked(true)
}

func (h *overlayHub) closeAllLocked(revoked bool) {
	for sub := range h.subs {
		delete(h.subs, sub)
		sub.close(revoked)
	}
}

func (h *overlayHub) validToken(candidate string) bool {
	h.mu.Lock()
	token := h.token
	h.mu.Unlock()
	if token == "" || len(candidate) != len(token) {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(candidate), []byte(token)) == 1
}

func (h *overlayHub) subscribe(lang string) (*overlaySub, []overlayEvent, error) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if len(h.subs) >= maxOverlaySubscribers {
		return nil, nil, errOverlayCapacity
	}
	sub := &overlaySub{
		lang:   strings.TrimSpace(lang),
		ch:     make(chan overlayEvent, 64),
		closed: make(chan struct{}),
	}
	h.subs[sub] = struct{}{}
	replay := make([]overlayEvent, 0, len(h.recent))
	for _, ev := range h.recent {
		if sub.accepts(ev) {
			replay = append(replay, ev)
		}
	}
	return sub, replay, nil
}

func (h *overlayHub) unsubscribe(sub *overlaySub) {
	h.mu.Lock()
	delete(h.subs, sub)
	h.mu.Unlock()
	sub.close(false)
}

func (h *overlayHub) publish(ev overlayEvent) {
	if ev.Timestamp == "" {
		ev.Timestamp = time.Now().UTC().Format(time.RFC3339Nano)
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	switch ev.Type {
	case "session_started":
		h.recent = []overlayEvent{ev}
	case "source_update", "translation_update":
		if n := len(h.recent); n > 0 && h.recent[n-1].Type == ev.Type && h.recent[n-1].TargetLanguage == ev.TargetLanguage {
			h.recent[n-1] = ev
		} else {
			h.recent = append(h.recent, ev)
		}
	default:
		h.recent = append(h.recent, ev)
	}
	if len(h.recent) > overlayReplayCap {
		h.recent = append([]overlayEvent(nil), h.recent[len(h.recent)-overlayReplayCap:]...)
	}
	for sub := range h.subs {
		if !sub.accepts(ev) {
			continue
		}
		select {
		case sub.ch <- ev:
		default:
			// Never stall live /ws/translate delivery for a slow overlay client.
		}
	}
}

func overlayTokenPayload(active bool, token string) map[string]any {
	if !active || token == "" {
		return map[string]any{"active": false}
	}
	q := url.Values{"token": {token}}.Encode()
	return map[string]any{
		"active":      true,
		"token":       token,
		"overlayPath": "/overlay?" + q,
		"apiPath":     "/api/overlay?" + q,
		"wsPath":      "/ws/overlay?" + q,
	}
}

func (a *App) overlayPage(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Content-Security-Policy", "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self' ws: wss:")
	_, _ = w.Write(overlayHTML)
}

func (a *App) getOverlayToken(w http.ResponseWriter, r *http.Request) {
	active, token := a.overlay.status()
	respond(w, 200, overlayTokenPayload(active, token))
}

func (a *App) createOverlayToken(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Rotate bool `json:"rotate"`
	}
	if r.Body != nil {
		r.Body = http.MaxBytesReader(w, r.Body, 4096)
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil && !errors.Is(err, io.EOF) {
			problem(w, 400, "Invalid JSON")
			return
		}
	}
	token := a.overlay.ensureToken(body.Rotate)
	respond(w, 200, overlayTokenPayload(true, token))
}

func (a *App) deleteOverlayToken(w http.ResponseWriter, r *http.Request) {
	a.overlay.revoke()
	respond(w, 200, map[string]any{"active": false})
}

func (a *App) overlayStream(w http.ResponseWriter, r *http.Request) {
	token := strings.TrimSpace(r.URL.Query().Get("token"))
	if !a.overlay.validToken(token) {
		problem(w, 401, "Invalid or inactive overlay token")
		return
	}
	sub, replay, err := a.overlay.subscribe(r.URL.Query().Get("lang"))
	if err != nil {
		problem(w, 429, "Too many overlay subscribers")
		return
	}
	defer a.overlay.unsubscribe(sub)

	ws, err := (&websocket.Upgrader{HandshakeTimeout: 10 * time.Second}).Upgrade(w, r, nil)
	if err != nil {
		return
	}
	defer ws.Close()

	ws.SetReadLimit(4096)
	_ = ws.SetReadDeadline(time.Now().Add(70 * time.Second))
	ws.SetPongHandler(func(string) error {
		return ws.SetReadDeadline(time.Now().Add(70 * time.Second))
	})

	readerDone := make(chan struct{})
	go func() {
		defer close(readerDone)
		for {
			if _, _, readErr := ws.ReadMessage(); readErr != nil {
				return
			}
		}
	}()

	writeEvent := func(ev overlayEvent) bool {
		_ = ws.SetWriteDeadline(time.Now().Add(10 * time.Second))
		return ws.WriteJSON(ev) == nil
	}

	if !writeEvent(overlayEvent{
		Type:      "overlay_connected",
		Timestamp: time.Now().UTC().Format(time.RFC3339Nano),
	}) {
		return
	}
	for _, ev := range replay {
		if !writeEvent(ev) {
			return
		}
	}

	ping := time.NewTicker(25 * time.Second)
	defer ping.Stop()

	for {
		select {
		case <-r.Context().Done():
			return
		case <-readerDone:
			return
		case <-sub.closed:
			if sub.revoked {
				_ = ws.SetWriteDeadline(time.Now().Add(2 * time.Second))
				_ = ws.WriteMessage(websocket.CloseMessage, websocket.FormatCloseMessage(overlayCloseRevoked, "overlay token revoked"))
			}
			return
		case ev := <-sub.ch:
			if !writeEvent(ev) {
				return
			}
		case <-ping.C:
			_ = ws.SetWriteDeadline(time.Now().Add(5 * time.Second))
			if err := ws.WriteMessage(websocket.PingMessage, nil); err != nil {
				return
			}
		}
	}
}
