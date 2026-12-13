package core

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"tomoru/internal/prefs"
)

type secretMap map[string][]byte

func (s secretMap) Get(k string) ([]byte, error) { return s[k], nil }
func (s secretMap) Set(k string, v []byte) error { s[k] = v; return nil }
func (s secretMap) Delete(k string) error        { delete(s, k); return nil }

func TestRemoveData(t *testing.T) {
	root := t.TempDir()
	settings, cache, models := filepath.Join(root, "settings"), filepath.Join(root, "cache"), filepath.Join(root, "Tomoru Models")
	for _, dir := range []string{filepath.Join(settings, "history"), cache, models} {
		os.MkdirAll(dir, 0o755)
	}
	p := prefs.Default("en")
	p.Endpoints = []prefs.Endpoint{{ID: "mine", Name: "Mine", URL: "http://localhost"}}
	p.ASRAPIs = []prefs.Service{{ID: "qwen-cloud", Key: true}}
	p.MTAPIs = []prefs.Service{{ID: HyMTCloud, Key: true}}
	p.ModelsDir = models
	b, _ := json.Marshal(p)
	os.WriteFile(filepath.Join(settings, "settings.json"), b, 0o644)
	os.WriteFile(filepath.Join(models, "Hy-MT3-1.8B-Q4_K_M.gguf"), []byte("model"), 0o644)
	secrets := secretMap{keyName("mine"): []byte("sk-1"), apiKey("qwen-cloud"): []byte("sk-2"), apiKey(HyMTCloud): []byte("sk-3"), "other": []byte("x")}

	if err := RemoveData(filepath.Join(settings, "settings.json"), nil, []string{settings, cache}, secrets); err != nil {
		t.Fatal(err)
	}
	for _, dir := range []string{settings, cache, models} {
		if _, err := os.Stat(dir); !os.IsNotExist(err) {
			t.Errorf("%s stays: %v", dir, err)
		}
	}
	for _, k := range []string{keyName("mine"), apiKey("qwen-cloud"), apiKey(HyMTCloud)} {
		if _, ok := secrets[k]; ok {
			t.Errorf("%s stays", k)
		}
	}
	if _, ok := secrets["other"]; !ok {
		t.Error("removed a secret that is not Tomoru's key")
	}
}
