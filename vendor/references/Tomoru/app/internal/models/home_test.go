package models

import (
	"fmt"
	"os"
	"path/filepath"
	"testing"
)

var realHome, realModels string

func TestMain(m *testing.M) {
	realHome, _ = os.UserHomeDir()
	realModels, _ = Dir()
	home, err := os.MkdirTemp("", "tomoru-home")
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	for _, k := range []string{"HOME", "USERPROFILE", "AppData", "LocalAppData", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME"} {
		os.Setenv(k, filepath.Join(home, k))
	}
	code := m.Run()
	os.RemoveAll(home)
	os.Exit(code)
}

func TestDirIsNotTheUsers(t *testing.T) {
	dir, err := Dir()
	if err != nil {
		t.Fatal(err)
	}
	if dir == realModels || !filepath.IsAbs(dir) {
		t.Errorf("tests use %s", dir)
	}
}
