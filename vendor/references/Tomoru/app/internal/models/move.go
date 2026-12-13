package models

import (
	"context"
	"errors"
	"io"
	"log"
	"os"
	"path/filepath"
	"strings"
	"time"
)

type Move struct {
	Active      bool
	Done, Total int64
	Err         error
}

const FolderName = "Tomoru Models"

func Destination(chosen, current string) string {
	chosen = filepath.Clean(chosen)
	if strings.EqualFold(filepath.Base(chosen), FolderName) {
		return chosen
	}
	if a, err := os.Stat(chosen); err == nil {
		if b, err := os.Stat(current); err == nil && os.SameFile(a, b) {
			return chosen
		}
	}
	return filepath.Join(chosen, FolderName)
}

var errBusy = errors.New("models: busy")

func (m *Manager) Moving() Move {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.move
}

func (m *Manager) Move(to string, done func(error)) {
	to = filepath.Clean(to)
	m.mu.Lock()
	switch {
	case m.closed || m.ctx.Err() != nil || m.move.Active:
		m.mu.Unlock()
		done(errBusy)
		return
	case to == filepath.Clean(m.dir):
		m.mu.Unlock()
		done(nil)
		return
	}
	from := m.dir
	m.move = Move{Active: true}
	var jobs []*job
	for _, j := range m.jobs {
		j.cancel()
		jobs = append(jobs, j)
	}
	m.wg.Add(1)
	m.mu.Unlock()
	m.changed()
	go func() {
		defer m.wg.Done()
		for _, j := range jobs {
			<-j.exited
		}
		all := m.catalogue()
		m.mu.Lock()
		m.statusDuringMove = map[string]Status{}
		for _, mod := range all {
			m.statusDuringMove[mod.ID] = onDisk(from, mod)
		}
		m.mu.Unlock()
		err := m.moveFiles(m.ctx, from, to, all)
		m.mu.Lock()
		m.move.Active, m.move.Err, m.statusDuringMove = false, err, nil
		m.mu.Unlock()
		m.changed()
		done(err)
	}()
}

type moving struct {
	from, to string
	size     int64
	how      moved
	link     string
}

type moved int

const (
	notYet moved = iota
	renamed
	copied
	there
)

func (m *Manager) moveFiles(ctx context.Context, from, to string, all []Model) error {
	if err := os.MkdirAll(to, 0o755); err != nil {
		return err
	}
	if a, err := os.Stat(from); err == nil {
		if b, err := os.Stat(to); err == nil && os.SameFile(a, b) {
			return nil
		}
	}
	var files []*moving
	var total int64
	for _, mod := range all {
		for _, f := range mod.Files {
			for _, name := range []string{f.Name, f.Name + ".part"} {
				src := filepath.Join(from, mod.Dir, name)
				if fi, err := os.Stat(src); err == nil && fi.Mode().IsRegular() {
					files = append(files, &moving{from: src, to: filepath.Join(to, mod.Dir, name), size: fi.Size()})
					total += fi.Size()
				}
			}
		}
		for _, f := range libEntries(from, to, mod) {
			files = append(files, f)
			total += f.size
		}
	}
	var done int64
	var told time.Time
	progress := func(n int64) {
		done += n
		if time.Since(told) > 250*time.Millisecond {
			told = time.Now()
			m.mu.Lock()
			m.move.Done, m.move.Total = done, total
			m.mu.Unlock()
			m.changed()
		}
	}
	progress(0)
	err := func() error {
		copying := false
		for _, f := range files {
			if err := ctx.Err(); err != nil {
				return err
			}
			if err := os.MkdirAll(filepath.Dir(f.to), 0o755); err != nil {
				return err
			}
			if f.link != "" {
				os.Remove(f.to)
				if err := os.Symlink(f.link, f.to); err != nil {
					return err
				}
				f.how = copied
				continue
			}
			if fi, err := os.Stat(f.to); err == nil && fi.Mode().IsRegular() && fi.Size() == f.size {
				f.how = there
				progress(f.size)
				continue
			}
			if !copying {
				err := m.rename(f.from, f.to)
				if err == nil {
					f.how = renamed
					progress(f.size)
					continue
				}
				if !errors.Is(err, errOtherDisk) {
					return err
				}
				copying = true
				if err := enoughSpace(to, total-done); err != nil {
					return err
				}
			}
			if err := copyFile(ctx, f.from, f.to, progress); err != nil {
				return err
			}
			f.how = copied
		}
		return nil
	}()
	if err != nil {
		for _, f := range files {
			switch f.how {
			case renamed:
				if err := os.Rename(f.to, f.from); err != nil {
					log.Println("models: not moved back:", err)
				}
			case copied:
				os.Remove(f.to)
			}
		}
		for _, mod := range all {
			removeEmpty(to, mod)
		}
		return err
	}
	m.mu.Lock()
	m.dir = to
	m.move.Done = total
	m.mu.Unlock()
	for _, f := range files {
		if f.how != renamed {
			if err := os.Remove(f.from); err != nil {
				log.Println("models: leaving", f.from+":", err)
			}
		}
	}
	for _, mod := range all {
		removeEmpty(from, mod)
	}
	os.Remove(from)
	return nil
}

func removeEmpty(dir string, mod Model) {
	if mod.Dir != "" {
		os.Remove(libPath(dir, mod))
		os.Remove(filepath.Join(dir, mod.Dir))
	}
}

func libEntries(from, to string, mod Model) []*moving {
	entries, err := os.ReadDir(libPath(from, mod))
	if err != nil {
		return nil
	}
	var out []*moving
	for _, e := range entries {
		src := filepath.Join(libPath(from, mod), e.Name())
		dst := filepath.Join(libPath(to, mod), e.Name())
		fi, err := os.Lstat(src)
		switch {
		case err != nil:
		case fi.Mode()&os.ModeSymlink != 0:
			target, err := os.Readlink(src)
			if err != nil {
				continue
			}
			out = append(out, &moving{from: src, to: dst, link: target})
		case fi.Mode().IsRegular():
			out = append(out, &moving{from: src, to: dst, size: fi.Size()})
		}
	}
	return out
}

func copyFile(ctx context.Context, src, dst string, progress func(int64)) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	tmp := dst + ".moving"
	out, err := os.Create(tmp)
	if err != nil {
		return err
	}
	err = func() error {
		buf := make([]byte, 1<<20)
		for {
			if err := ctx.Err(); err != nil {
				return err
			}
			n, rerr := in.Read(buf)
			if n > 0 {
				if _, err := out.Write(buf[:n]); err != nil {
					return err
				}
				progress(int64(n))
			}
			if rerr == io.EOF {
				return nil
			}
			if rerr != nil {
				return rerr
			}
		}
	}()
	if cerr := out.Close(); err == nil {
		err = cerr
	}
	if err == nil {
		err = os.Rename(tmp, dst)
	}
	if err != nil {
		os.Remove(tmp)
	}
	return err
}
