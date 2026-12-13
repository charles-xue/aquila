package models

import (
	"os"
	"path/filepath"
	"testing"
)

func TestRemove(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "Tomoru Models")
	os.MkdirAll(dir, 0o755)
	withTwo(t, dir)
	os.WriteFile(filepath.Join(dir, "a.gguf.part"), []byte("a"), 0o644)
	if err := Remove(dir); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(dir); !os.IsNotExist(err) {
		t.Errorf("the emptied folder stays: %v", err)
	}

	withTwo(t, dir)
	mine := []string{filepath.Join(dir, "notes.txt"), filepath.Join(dir, "b-1", "notes.txt")}
	for _, f := range mine {
		os.WriteFile(f, []byte("mine"), 0o644)
	}
	if err := Remove(dir); err != nil {
		t.Fatal(err)
	}
	for _, f := range mine {
		if _, err := os.Stat(f); err != nil {
			t.Errorf("removed the user's %s: %v", f, err)
		}
	}
	for _, f := range []string{filepath.Join(dir, "a.gguf"), filepath.Join(dir, "b-1", "b.onnx")} {
		if _, err := os.Stat(f); !os.IsNotExist(err) {
			t.Errorf("%s stays: %v", f, err)
		}
	}
}
