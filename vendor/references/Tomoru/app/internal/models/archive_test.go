package models

import (
	"archive/tar"
	"bytes"
	"compress/gzip"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
)

type entry struct {
	name, body, link string
}

func tarball(t *testing.T, entries ...entry) []byte {
	t.Helper()
	var buf bytes.Buffer
	gz := gzip.NewWriter(&buf)
	tw := tar.NewWriter(gz)
	for _, e := range entries {
		if e.link != "" {
			if err := tw.WriteHeader(&tar.Header{Name: e.name, Typeflag: tar.TypeSymlink, Linkname: e.link}); err != nil {
				t.Fatal(err)
			}
			continue
		}
		if err := tw.WriteHeader(&tar.Header{Name: e.name, Typeflag: tar.TypeReg, Mode: 0o755, Size: int64(len(e.body))}); err != nil {
			t.Fatal(err)
		}
		if _, err := tw.Write([]byte(e.body)); err != nil {
			t.Fatal(err)
		}
	}
	if err := tw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := gz.Close(); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func TestArchive(t *testing.T) {
	lib, versioned := "libnemo_speech_asr_c.dylib", "libnemo_speech_asr_c.1.dylib"
	switch runtime.GOOS {
	case "windows":
		lib, versioned = "nemo_speech_asr_c.dll", ""
	case "linux":
		lib, versioned = "libnemo_speech_asr_c.so", "libnemo_speech_asr_c.so.1"
	}
	tts := strings.Replace(lib, "asr_c", "tts", 1)
	entries := []entry{
		{"rt/bin/nemo-speech", "the program", ""},
		{"rt/include/nemo_speech/asr.h", "the header", ""},
		{"rt/lib/" + tts, "the speech", ""},
	}
	if versioned == "" {
		entries = append(entries, entry{"rt/lib/" + lib, "the library", ""})
	} else {
		entries = append(entries,
			entry{"rt/lib/" + versioned, "the library", ""},
			entry{"rt/lib/" + lib, "", versioned})
	}
	archive := tarball(t, entries...)
	model := []byte("the speaker model")
	old := All
	All = []Model{{ID: "a", Dir: "a", Size: int64(len(model) + len(archive)), Repo: "r",
		Files:   []File{{"a.gguf", int64(len(model)), sha(model)}},
		Archive: &Archive{Name: "rt.tar.gz", Size: int64(len(archive)), SHA256: sha(archive), Links: []string{"https://github.test/rt.tar.gz", "https://modelscope.test/rt.tar.gz"}},
	}}
	t.Cleanup(func() { All = old })
	var mu sync.Mutex
	var asked []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		asked = append(asked, r.Host+r.URL.Path)
		mu.Unlock()
		switch {
		case r.URL.Path == "/rt.tar.gz":
			w.Write(archive)
		default:
			w.Write(model)
		}
	}))
	defer srv.Close()
	dir := t.TempDir()
	m := NewManager(dir, HuggingFaceFirst, nil)
	defer m.Close()
	redirect(m, srv)

	m.Download("a")
	if st := wait(t, m, "a", Ready); st.Done != st.Total {
		t.Fatalf("status %+v", st)
	}
	if m.LibDir("a") != filepath.Join(dir, "a", "lib") {
		t.Errorf("lib dir %q", m.LibDir("a"))
	}
	if _, err := os.Stat(filepath.Join(m.LibDir("a"), lib)); err != nil {
		t.Errorf("the library is not unpacked: %v", err)
	}
	if _, err := os.Stat(filepath.Join(m.LibDir("a"), "nemo-speech")); !os.IsNotExist(err) {
		t.Error("the program is unpacked too")
	}
	if _, err := os.Stat(filepath.Join(m.LibDir("a"), tts)); !os.IsNotExist(err) {
		t.Error("another model's library is unpacked too")
	}
	if _, err := os.Stat(filepath.Join(dir, "a", "rt.tar.gz")); !os.IsNotExist(err) {
		t.Error("the archive is left")
	}
	if versioned != "" {
		if target, err := os.Readlink(filepath.Join(m.LibDir("a"), lib)); err != nil || target != versioned {
			t.Errorf("the link points at %q, %v", target, err)
		}
	}
	archives := func() int {
		mu.Lock()
		defer mu.Unlock()
		n := 0
		for _, a := range asked {
			if strings.HasSuffix(a, "/rt.tar.gz") {
				n++
			}
		}
		return n
	}
	if n := archives(); n != 1 {
		t.Errorf("the archive was asked for %d times", n)
	}

	if err := m.Delete("a"); err != nil || m.Status("a").State != Missing {
		t.Errorf("delete: %v, %+v", err, m.Status("a"))
	}
	if _, err := os.Stat(filepath.Join(dir, "a")); !os.IsNotExist(err) {
		t.Error("the unpacked directory is left")
	}

	os.MkdirAll(filepath.Join(dir, "a"), 0o755)
	if err := os.WriteFile(filepath.Join(dir, "a", "rt.tar.gz"), archive, 0o644); err != nil {
		t.Fatal(err)
	}
	if st := m.Status("a"); st.Done != int64(len(archive)) {
		t.Errorf("a kept archive counts %d of %d", st.Done, len(archive))
	}
	m.Download("a")
	wait(t, m, "a", Ready)
	if n := archives(); n != 1 {
		t.Errorf("a kept archive was downloaded again (%d requests)", n)
	}
}

func TestDiarizer(t *testing.T) {
	m := Diarizer(false)
	if m.Archive == nil {
		t.Skip("no NeMo-Speech.cpp archive for " + runtime.GOOS + "/" + runtime.GOARCH)
	}
	if m.Size != 107012128+m.Archive.Size {
		t.Errorf("size %d with a %d byte archive", m.Size, m.Archive.Size)
	}
	if got := ArchiveURLs(*m.Archive, HuggingFaceFirst); len(got) != 2 || !strings.Contains(got[0], "github.com") {
		t.Errorf("GitHub first: %q", got)
	}
	if got := ArchiveURLs(*m.Archive, ModelScopeFirst); len(got) != 2 || !strings.Contains(got[0], "modelscope") {
		t.Errorf("ModelScope first: %q", got)
	}
	if !strings.HasSuffix(m.Archive.Links[0], m.Archive.Name) {
		t.Errorf("links %q do not end with %q", m.Archive.Links, m.Archive.Name)
	}
	if m.Archive.Links[0] != m.Archive.Links[1] && strings.Split(m.Archive.Links[0], "/v0.3.0")[1] != strings.Split(m.Archive.Links[1], "/v0.3.0")[1] {
		t.Errorf("the mirrors hold different files: %q", m.Archive.Links)
	}
}

func TestDiarizerRuntimeAfterGPUFound(t *testing.T) {
	cpu, gpu := Diarizer(false).Archive, Diarizer(true).Archive
	if cpu == nil || cpu.Name == gpu.Name {
		t.Skip("one NeMo-Speech.cpp archive for " + runtime.GOOS + "/" + runtime.GOARCH)
	}
	var found atomic.Bool
	m := NewManagerContext(t.Context(), t.TempDir(), HuggingFaceFirst, nil, WithGPU(found.Load))
	defer m.Close()
	m.Status(DiarizerID)
	found.Store(true)
	if got := m.diarizer().Archive.Name; got != gpu.Name {
		t.Errorf("runtime %s once the GPU is found", got)
	}
}
