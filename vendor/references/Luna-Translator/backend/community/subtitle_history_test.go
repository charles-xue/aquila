package community

import (
	"reflect"
	"testing"
)

func TestHistoryKeepsSubtitleTimelinesAndTurnOffsets(t *testing.T) {
	dir := t.TempDir()
	app := testApp(t, dir)
	token := app.issueToken()
	inputs := []map[string]any{
		{"sessionId": "solo-test", "units": []any{
			map[string]any{
				"id": "solo", "startMs": float64(0), "source": "Synthetic source.", "text": "Synthetic translation.",
				"subtitleTracks": map[string]any{
					"source":      []any{map[string]any{"startMs": float64(23000), "endMs": float64(24000), "text": "Synthetic source."}},
					"translation": []any{map[string]any{"startMs": float64(27000), "endMs": float64(29000), "text": "Synthetic translation."}},
				},
			},
		}},
		{"sessionId": "one:two", "units": []any{
			map[string]any{"id": "conversation-turn/two/whole-turn", "startMs": float64(0), "subtitleStartMs": float64(15000), "sourceLanguage": "en", "source": "Synthetic turn."},
		}},
	}

	for _, input := range inputs {
		status, saved := request(t, app, "POST", "/api/consumer/history", token, input)
		if status != 201 || !reflect.DeepEqual(saved["units"], input["units"]) {
			t.Fatalf("save status=%d, units=%#v", status, saved["units"])
		}
		app = testApp(t, dir)
		status, loaded := request(t, app, "GET", "/api/consumer/history/"+saved["id"].(string), token, nil)
		if status != 200 || !reflect.DeepEqual(loaded["units"], input["units"]) {
			t.Fatalf("read after restart status=%d, units=%#v", status, loaded["units"])
		}
	}
}
