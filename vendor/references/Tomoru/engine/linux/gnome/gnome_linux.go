package gnome

// #cgo pkg-config: gio-2.0
// #include <glib.h>
// #include <stdlib.h>
// #include "gnome_linux.h"
import "C"

import (
	"embed"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"unsafe"

	"tomoru-engine-shared"
)

//go:embed extension
var extension embed.FS

type metadata struct {
	UUID    string  `json:"uuid"`
	Version float64 `json:"version"`
}

const (
	SelectionSince = 1
	PointerSince   = 2
)

var watching struct {
	found     func(text string, at image.Point)
	dismissed func(at image.Point)
	moved     func(at image.Point)
	ended     string
}

func Present() bool { return C.tc_gnome_present() != 0 }

func bundled() metadata {
	var m metadata
	b, err := extension.ReadFile("extension/metadata.json")
	if err != nil || json.Unmarshal(b, &m) != nil {
		panic("the bundled GNOME Shell extension has no metadata")
	}
	return m
}

func folder(uuid string) (string, error) {
	data := os.Getenv("XDG_DATA_HOME")
	if data == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			return "", err
		}
		data = filepath.Join(home, ".local", "share")
	}
	return filepath.Join(data, "gnome-shell", "extensions", uuid), nil
}

func installed(uuid string) (metadata, error) {
	var m metadata
	dir, err := folder(uuid)
	if err != nil {
		return m, err
	}
	b, err := os.ReadFile(filepath.Join(dir, "metadata.json"))
	if err == nil {
		err = json.Unmarshal(b, &m)
	}
	return m, err
}

func install(uuid string) error {
	dir, err := folder(uuid)
	if err != nil {
		return err
	}
	files, err := fs.Sub(extension, "extension")
	if err != nil {
		return err
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	return fs.WalkDir(files, ".", func(path string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return err
		}
		b, err := fs.ReadFile(files, path)
		if err != nil {
			return err
		}
		return replace(filepath.Join(dir, path), b)
	})
}

func replace(name string, b []byte) error {
	f, err := os.CreateTemp(filepath.Dir(name), "."+filepath.Base(name)+"-*")
	if err != nil {
		return err
	}
	_, err = f.Write(b)
	err = errors.Join(err, f.Chmod(0o644), f.Close())
	if err == nil {
		err = os.Rename(f.Name(), name)
	}
	if err != nil {
		os.Remove(f.Name())
	}
	return err
}

func Access(request bool, since float64) (shared.Access, error) {
	var why [256]C.char
	fail := func() (shared.Access, error) { return shared.AccessDenied, errors.New(C.GoString(&why[0])) }
	if C.tc_gnome_extensions_allowed(&why[0], C.int(len(why))) == 0 {
		return fail()
	}
	ours := bundled()
	uuid := C.CString(ours.UUID)
	defer C.free(unsafe.Pointer(uuid))
	if old, err := installed(ours.UUID); err == nil && old.Version < ours.Version && C.tc_gnome_extension_enabled(uuid) != 0 {
		request = true
	}
	if request {
		if err := install(ours.UUID); err != nil {
			return shared.AccessDenied, fmt.Errorf("installing the GNOME Shell extension: %w", err)
		}
		if C.tc_gnome_enable(uuid, &why[0], C.int(len(why))) == 0 {
			return fail()
		}
	}
	var state C.int
	var version C.double
	if C.tc_gnome_extension(uuid, &state, &version, &why[0], C.int(len(why))) == 0 {
		return fail()
	}
	loaded := float64(version) == ours.Version
	onDisk, _ := installed(ours.UUID)
	switch {
	case state == C.TC_EXTENSION_ACTIVE && float64(version) >= since:
		return shared.AccessGranted, nil
	case loaded && (state == C.TC_EXTENSION_ERROR || state == C.TC_EXTENSION_OUT_OF_DATE):
		return shared.AccessDenied, fmt.Errorf("GNOME Shell can't run Tomoru's extension: %s", C.GoString(&why[0]))
	case onDisk.Version == ours.Version && C.tc_gnome_extension_enabled(uuid) != 0:
		return shared.AccessRelogin, nil
	}
	return shared.AccessUnknown, nil
}

func serve(start func(why *C.char, n C.int) C.int) error {
	runtime.LockOSThread()
	var why [256]C.char
	if start(&why[0], C.int(len(why))) == 0 {
		return fmt.Errorf("%w: %s", shared.ErrNoAccess, C.GoString(&why[0]))
	}
	for watching.ended == "" {
		C.g_main_context_iteration(nil, 1)
	}
	return fmt.Errorf("%w: %s", shared.ErrNoAccess, watching.ended)
}

func Watch(found func(text string, at image.Point), dismissed func(at image.Point)) error {
	watching.found, watching.dismissed = found, dismissed
	return serve(func(why *C.char, n C.int) C.int { return C.tc_gnome_start(why, n) })
}

func Stop() { C.tc_gnome_stop() }

func Follow(moved func(at image.Point)) error {
	watching.moved = moved
	return serve(func(why *C.char, n C.int) C.int { return C.tc_gnome_follow(why, n) })
}

func Unfollow() { C.tc_gnome_unfollow() }

//export tomoruGnomeFound
func tomoruGnomeFound(text *C.char, x, y C.int) {
	watching.found(C.GoString(text), image.Pt(int(x), int(y)))
}

//export tomoruGnomeDismissed
func tomoruGnomeDismissed(x, y C.int) { watching.dismissed(image.Pt(int(x), int(y))) }

//export tomoruGnomeMoved
func tomoruGnomeMoved(x, y C.int) { watching.moved(image.Pt(int(x), int(y))) }

//export tomoruGnomeEnded
func tomoruGnomeEnded(why *C.char) {
	if watching.ended == "" {
		watching.ended = C.GoString(why)
	}
}
