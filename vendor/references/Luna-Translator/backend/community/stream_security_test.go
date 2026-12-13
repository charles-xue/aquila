package community

import (
	"net/http"
	"net/http/httptest"
	"simultrans/core"
	"strings"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

func waitForSlotsDrained(t *testing.T, app *App) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if len(app.slots) == 0 {
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for active slots to drain: remaining=%d", len(app.slots))
}

func TestUnauthenticatedTranslateConnectionsDoNotExhaustSessionSlots(t *testing.T) {
	app := testApp(t, t.TempDir())
	server := httptest.NewServer(app)
	defer server.Close()
	wsURL := "ws" + strings.TrimPrefix(server.URL, "http") + "/ws/translate"

	// Open 4 silent unauthenticated WebSocket connections (the exact slot count).
	var idle []*websocket.Conn
	defer func() {
		for _, c := range idle {
			_ = c.Close()
		}
	}()
	for i := 0; i < cap(app.slots); i++ {
		ws, resp, err := websocket.DefaultDialer.Dial(wsURL, nil)
		if err != nil {
			t.Fatalf("idle connection %d failed: %v (resp=%v)", i, err, resp)
		}
		idle = append(idle, ws)
	}

	// Legitimate authenticated owner session must still upgrade and complete.
	token := app.issueToken()
	status, admitted := request(t, app, "POST", "/api/consumer/ws/session", token, map[string]string{"provider": "demo"})
	if status != http.StatusOK {
		t.Fatalf("preflight failed: %d %v", status, admitted)
	}
	ownerWS, resp, err := websocket.DefaultDialer.Dial(wsURL, nil)
	if err != nil {
		t.Fatalf("legitimate owner blocked by idle unauthenticated connections: %v (resp=%v)", err, resp)
	}
	defer ownerWS.Close()
	_ = ownerWS.SetReadDeadline(time.Now().Add(4 * time.Second))

	if err := ownerWS.WriteJSON(map[string]any{
		"type":            "start",
		"provider":        "demo",
		"sessionId":       admitted["sessionId"],
		"ticket":          admitted["ticket"],
		"sourceLanguage":  "zh",
		"targetLanguages": []string{"en"},
	}); err != nil {
		t.Fatal(err)
	}
	var started core.Event
	if err := ownerWS.ReadJSON(&started); err != nil || started.Type != "session_started" {
		t.Fatalf("expected session_started, got %+v err=%v", started, err)
	}
	_ = ownerWS.WriteJSON(map[string]string{"type": "stop"})
	for {
		var ev core.Event
		if err := ownerWS.ReadJSON(&ev); err != nil {
			t.Fatalf("read until finished: %v", err)
		}
		if ev.State == "finished" {
			break
		}
	}
}

func TestPreAuthPendingLimitAndQueryTicketBypass(t *testing.T) {
	app := testApp(t, t.TempDir())
	server := httptest.NewServer(app)
	defer server.Close()
	wsBase := "ws" + strings.TrimPrefix(server.URL, "http") + "/ws/translate"

	// Invalid query ticket must be rejected with 401 before WebSocket upgrade.
	_, resp, err := websocket.DefaultDialer.Dial(wsBase+"?ticket=invalid-ticket", nil)
	if err == nil || resp == nil || resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401 for invalid query ticket, got resp=%v err=%v", resp, err)
	}

	// Saturate per-IP pre-auth pending connections.
	var held []*websocket.Conn
	defer func() {
		for _, c := range held {
			_ = c.Close()
		}
	}()
	for i := 0; i < maxPreAuthPerIP; i++ {
		ws, _, dialErr := websocket.DefaultDialer.Dial(wsBase, nil)
		if dialErr != nil {
			t.Fatalf("pre-auth dial %d failed: %v", i, dialErr)
		}
		held = append(held, ws)
	}

	// Next unauthenticated connection from the same IP must be rejected with 429 before upgrade.
	_, resp, err = websocket.DefaultDialer.Dial(wsBase, nil)
	if err == nil || resp == nil || resp.StatusCode != http.StatusTooManyRequests {
		t.Fatalf("expected 429 after saturating per-IP pre-auth cap, got resp=%v err=%v", resp, err)
	}

	// A legitimate client presenting a valid ?ticket= must bypass the saturated unauthenticated pool.
	token := app.issueToken()
	_, admitted := request(t, app, "POST", "/api/consumer/ws/session", token, map[string]string{"provider": "demo"})
	ticket := admitted["ticket"].(string)
	ownerWS, resp, err := websocket.DefaultDialer.Dial(wsBase+"?ticket="+ticket, nil)
	if err != nil {
		t.Fatalf("valid ?ticket= did not bypass saturated unauthenticated pre-auth cap: %v (resp=%v)", err, resp)
	}
	defer ownerWS.Close()
	_ = ownerWS.SetReadDeadline(time.Now().Add(4 * time.Second))

	if err := ownerWS.WriteJSON(map[string]any{
		"type":            "start",
		"provider":        "demo",
		"sessionId":       admitted["sessionId"],
		"ticket":          ticket,
		"sourceLanguage":  "zh",
		"targetLanguages": []string{"en"},
	}); err != nil {
		t.Fatal(err)
	}
	var started core.Event
	if err := ownerWS.ReadJSON(&started); err != nil || started.Type != "session_started" {
		t.Fatalf("expected session_started with query ticket, got %+v err=%v", started, err)
	}
	_ = ownerWS.Close()
	waitForSlotsDrained(t, app)
}

func TestAuthenticatedSessionsEnforceSlotCapacity(t *testing.T) {
	app := testApp(t, t.TempDir())
	server := httptest.NewServer(app)
	defer server.Close()
	wsURL := "ws" + strings.TrimPrefix(server.URL, "http") + "/ws/translate"
	token := app.issueToken()

	startAuthSession := func() (*websocket.Conn, core.Event) {
		t.Helper()
		_, admitted := request(t, app, "POST", "/api/consumer/ws/session", token, map[string]string{"provider": "demo"})
		ws, _, err := websocket.DefaultDialer.Dial(wsURL, nil)
		if err != nil {
			t.Fatal(err)
		}
		_ = ws.SetReadDeadline(time.Now().Add(4 * time.Second))
		if err := ws.WriteJSON(map[string]any{
			"type":            "start",
			"provider":        "demo",
			"sessionId":       admitted["sessionId"],
			"ticket":          admitted["ticket"],
			"sourceLanguage":  "zh",
			"targetLanguages": []string{"en"},
		}); err != nil {
			t.Fatal(err)
		}
		var first core.Event
		if err := ws.ReadJSON(&first); err != nil {
			t.Fatal(err)
		}
		return ws, first
	}

	var active []*websocket.Conn
	closeActive := func() {
		for _, c := range active {
			_ = c.Close()
		}
		active = nil
		waitForSlotsDrained(t, app)
	}
	defer closeActive()
	for i := 0; i < cap(app.slots); i++ {
		ws, ev := startAuthSession()
		if ev.Type != "session_started" {
			t.Fatalf("authenticated session %d failed to start: %+v", i, ev)
		}
		active = append(active, ws)
	}

	extraWS, ev := startAuthSession()
	_ = extraWS.Close()
	if ev.Type != "error" || ev.Code != "session_capacity" {
		t.Fatalf("expected session_capacity error for 5th authenticated session, got %+v", ev)
	}
	closeActive()
}
