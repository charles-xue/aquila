package main

import (
	"encoding/base64"
	"flag"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"runtime"
	"unsafe"

	"github.com/ebitengine/purego"
)

type diarCfg struct {
	Size      uintptr
	ModelPath *byte
	GPU       int32
	_         int32
	Preset    *byte
	Chunk     int32
	Right     int32
	Left      int32
	FIFO      int32
	SpkCache  int32
	Update    int32
}

type diarSegment struct {
	Start, End float64
	Speaker    int32
	_          int32
}

type diarizer struct {
	model, stream unsafe.Pointer
	push          func(unsafe.Pointer, *float32, uintptr, int32) int32
	segments      func(unsafe.Pointer, unsafe.Pointer, *diarSegment, uintptr, *uintptr) int32
	frames        func(unsafe.Pointer) int64
	framed        int64
	speaker       int
	min           float64
	fed           float64
	after         float64
}

func libName() string {
	switch runtime.GOOS {
	case "windows":
		return "nemo_speech_asr_c.dll"
	case "darwin":
		return "libnemo_speech_asr_c.dylib"
	}
	return "libnemo_speech_asr_c.so"
}

func openDiarizer(lib, model string, gpu, chunk, right int32, minDur float64) (*diarizer, error) {
	path := filepath.Join(lib, libName())
	if _, err := os.Stat(path); err != nil {
		return nil, err
	}
	handle, err := openLibrary(path)
	if err != nil {
		return nil, err
	}
	var (
		create      func(*diarCfg, *unsafe.Pointer) int32
		destroy     func(unsafe.Pointer)
		open        func(unsafe.Pointer, *unsafe.Pointer) int32
		push        func(unsafe.Pointer, *float32, uintptr, int32) int32
		segments    func(unsafe.Pointer, unsafe.Pointer, *diarSegment, uintptr, *uintptr) int32
		closeStream func(unsafe.Pointer)
		frames      func(unsafe.Pointer) int64
	)
	purego.RegisterLibFunc(&create, handle, "nemo_speech_diar_create")
	purego.RegisterLibFunc(&destroy, handle, "nemo_speech_diar_destroy")
	purego.RegisterLibFunc(&open, handle, "nemo_speech_diar_stream_open")
	purego.RegisterLibFunc(&push, handle, "nemo_speech_diar_stream_push_f32")
	purego.RegisterLibFunc(&segments, handle, "nemo_speech_diar_segments")
	purego.RegisterLibFunc(&closeStream, handle, "nemo_speech_diar_stream_close")
	purego.RegisterLibFunc(&frames, handle, "nemo_speech_diar_frame_count")

	cfg := diarCfg{Size: unsafe.Sizeof(diarCfg{}), ModelPath: cstring(model), GPU: gpu, Preset: cstring("v3-streaming"), Chunk: chunk, Right: right}
	var m unsafe.Pointer
	if st := create(&cfg, &m); st != 0 {
		return nil, fmt.Errorf("diarize: create failed with %d", st)
	}
	var warm unsafe.Pointer
	if st := open(m, &warm); st == 0 {
		silence := make([]float32, rate)
		push(warm, &silence[0], uintptr(len(silence)), rate)
		closeStream(warm)
	}
	var s unsafe.Pointer
	if st := open(m, &s); st != 0 {
		destroy(m)
		return nil, fmt.Errorf("diarize: stream open failed with %d", st)
	}
	return &diarizer{model: m, stream: s, push: push, segments: segments, frames: frames, min: minDur, after: -1}, nil
}

func (d *diarizer) feed(samples []float32) {
	if len(samples) == 0 {
		return
	}
	if st := d.push(d.stream, &samples[0], uintptr(len(samples)), rate); st != 0 {
		log.Printf("diarize: push failed with %d", st)
		return
	}
	d.fed += float64(len(samples)) / rate
	d.poll()
}

func (d *diarizer) poll() {
	n := d.frames(d.stream)
	if n == d.framed {
		return
	}
	d.framed = n
	var count uintptr
	d.segments(d.stream, nil, nil, 0, &count)
	if count == 0 {
		return
	}
	segs := make([]diarSegment, count)
	d.segments(d.stream, nil, &segs[0], count, &count)
	at, spk, ok := d.solo(segs)
	if !ok {
		return
	}
	d.after, d.speaker = at, spk
	send(Event{Type: "speaker", T: at, Speaker: spk})
}

const step = 0.08

func (d *diarizer) solo(segs []diarSegment) (float64, int, bool) {
	from := max(d.after+step, d.fed-10, 0)
	var end float64
	for _, s := range segs {
		end = max(end, s.End)
	}
	n := int((end - from) / step)
	if n <= 0 {
		return 0, 0, false
	}
	active := make([]int, n)
	for _, s := range segs {
		if s.End <= from {
			continue
		}
		for i := max(0, int((s.Start-from)/step)); i < n && from+float64(i)*step < s.End; i++ {
			switch {
			case active[i] == 0:
				active[i] = int(s.Speaker)
			case active[i] != int(s.Speaker):
				active[i] = -1
			}
		}
	}
	for i := 0; i < n; {
		k := active[i]
		if k <= 0 || k == d.speaker {
			i++
			continue
		}
		j := i
		for j < n && active[j] == k {
			j++
		}
		if float64(j-i)*step >= d.min {
			return from + float64(i)*step, k, true
		}
		if j == n {
			return 0, 0, false
		}
		i = j
	}
	return 0, 0, false
}

func cstring(s string) *byte {
	b := append([]byte(s), 0)
	return &b[0]
}

func diarizeServe(args []string) error {
	fs := flag.NewFlagSet("diarize", flag.ExitOnError)
	lib := fs.String("lib", "", "the directory the NeMo-Speech.cpp libraries were unpacked into")
	model := fs.String("model", "", "the Sortformer GGUF file")
	gpu := fs.Int("gpu", -1, "GPU device index, -1 for the CPU")
	chunk := fs.Int("chunk", 9, "chunk length in 80 ms encoder frames")
	right := fs.Int("right", 4, "right context in 80 ms encoder frames")
	minDur := fs.Float64("min", .4, "how long a new voice must speak alone to count as a turn")
	fs.Parse(args)
	d, err := openDiarizer(*lib, *model, int32(*gpu), int32(*chunk), int32(*right), *minDur)
	if err != nil {
		fail("runtime-failed", "%v", err)
	}
	log.Printf("diarizing with %s, gpu %d, chunk %d, right %d", *model, *gpu, *chunk, *right)
	send(Event{Type: "ready"})
	return readCommands(os.Stdin, func(c Command) error {
		if c.Type != "diarize" {
			return nil
		}
		b, err := base64.StdEncoding.DecodeString(c.PCM)
		if err != nil {
			return fmt.Errorf("diarize: %w", err)
		}
		if len(b)%2 != 0 {
			return fmt.Errorf("diarize: incomplete PCM sample")
		}
		samples := make([]float32, len(b)/2)
		for i := range samples {
			samples[i] = float32(int16(uint16(b[2*i])|uint16(b[2*i+1])<<8)) / 32768
		}
		d.feed(samples)
		return nil
	})
}
