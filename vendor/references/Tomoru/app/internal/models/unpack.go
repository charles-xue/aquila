package models

import (
	"archive/tar"
	"archive/zip"
	"compress/gzip"
	"context"
	"errors"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strings"
)

func unpack(ctx context.Context, archive, dir string) error {
	tmp := dir + ".unpacking"
	if err := os.RemoveAll(tmp); err != nil {
		return err
	}
	if err := os.MkdirAll(tmp, 0o755); err != nil {
		return err
	}
	var err error
	if strings.HasSuffix(archive, ".zip") {
		err = unzip(ctx, archive, tmp)
	} else {
		err = untar(ctx, archive, tmp)
	}
	if err == nil {
		err = os.RemoveAll(dir)
	}
	if err == nil {
		err = os.Rename(tmp, dir)
	}
	if err != nil {
		os.RemoveAll(tmp)
		return err
	}
	os.Remove(archive)
	return nil
}

func library(name string) bool {
	switch {
	case strings.Contains(name, "_tts"), strings.Contains(name, "_nmt"):
		return false
	case runtime.GOOS == "windows":
		return strings.HasSuffix(name, ".dll")
	case runtime.GOOS == "darwin":
		return strings.HasSuffix(name, ".dylib")
	}
	return strings.Contains(name, ".so")
}

func untar(ctx context.Context, path, dir string) error {
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()
	gz, err := gzip.NewReader(f)
	if err != nil {
		return err
	}
	defer gz.Close()
	tr := tar.NewReader(gz)
	var links [][2]string
	for {
		h, err := tr.Next()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return err
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		name := filepath.Base(h.Name)
		switch {
		case h.Typeflag == tar.TypeReg && library(name):
			if err := writeFile(filepath.Join(dir, name), tr); err != nil {
				return err
			}
		case h.Typeflag == tar.TypeSymlink && library(name):
			links = append(links, [2]string{name, filepath.Base(h.Linkname)})
		}
	}
	for _, l := range links {
		link := filepath.Join(dir, l[0])
		if _, err := os.Stat(link); err == nil {
			continue
		}
		if _, err := os.Stat(filepath.Join(dir, l[1])); err != nil {
			continue
		}
		if err := os.Symlink(l[1], link); err != nil {
			return err
		}
	}
	return nil
}

func unzip(ctx context.Context, path, dir string) error {
	r, err := zip.OpenReader(path)
	if err != nil {
		return err
	}
	defer r.Close()
	for _, f := range r.File {
		name := filepath.Base(f.Name)
		if f.FileInfo().IsDir() || !library(name) {
			continue
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		rc, err := f.Open()
		if err != nil {
			return err
		}
		err = writeFile(filepath.Join(dir, name), rc)
		rc.Close()
		if err != nil {
			return err
		}
	}
	return nil
}

func writeFile(path string, r io.Reader) error {
	f, err := os.OpenFile(path, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o755)
	if err != nil {
		return err
	}
	if _, err := io.Copy(f, r); err != nil {
		f.Close()
		return err
	}
	return f.Close()
}
