# ADR 014: Speaker names, and cutting speech where the voice changes

[中文](014-speaker-diarization_zh.md)

Date: 2026-12-02. Status: proposed.

## Context

Subtitles name nobody. In an interview or a podcast two voices take turns inside one stretch of
speech, and the app cuts stretches by voice activity alone (`app/internal/asr/batch`), then by
punctuation and length (`app/internal/segment`). Both voices therefore sit in one stretch, become
one sentence, and are translated as one: the translation answers the other side, or merges both.

The first version of this change told voices apart with CAM++ embeddings compared against running
centroids. On three real podcasts it found the turn within a second of where it happened 3 times
in 19 for English, 1 in 28 for Chinese and 0 in 16 for Japanese: two ranges of cosine similarity
overlap, so no threshold separates the voices, and the streaming centroids drift. NVIDIA's
Nemotron 3 Diarization (streaming Sortformer, 8 speakers, openmdw-1.1) found 13 of 19, 25 of 28
and 12 of 16 on the same audio.

## Decision

1. **The diarization model is Nemotron 3 Diarization**, one `q8_0` GGUF (107 MB) from
   `nvidia/Nemotron-3-Diarization`, mirrored on ModelScope as
   `nv-community/Nemotron-3-Diarization`. It streams and yields segments itself, so nothing is
   clustered in the app.
2. **It runs inside `tomoru-asr`**, a new `diarize` subcommand: `diarize` commands carry 16 kHz
   mono PCM, every speaker change is one `speaker` event with the time it began, and `ready`
   follows a successful load. The app keeps owning the audio and the cuts, as it does for
   recognition.
3. **The runtime is loaded at run time, not linked.** NeMo-Speech.cpp ships per-backend archives
   (Metal, CUDA, Vulkan, CPU), and a build linked against one fails to start where its GPU library
   is missing — taking recognition down with it. `purego` opens
   `nemo_speech_asr_c.{dylib,so,dll}`, so a broken or missing runtime costs diarization only, and
   the reason reaches the log and the settings note.
4. **The runtime is part of the model in the catalogue**: one download of the GGUF and a pinned
   NeMo-Speech.cpp v0.3.0 archive, from GitHub first and its ModelScope mirror second, through the
   proxy the settings name. The archive is picked for the machine before the download starts —
   Metal on macOS arm64, Vulkan where Windows x64 or Linux x64 has a GPU and their CPU build
   otherwise — because each build links its own backend. Only the libraries are unpacked, into
   `lib` beside the model; the archive is removed once they are there, and deleting the model
   takes the directory with it.
5. **Geometry is `chunk 9` and `right context 4`** (80 ms frames, about a second of latency), with
   the model's own speaker cache, FIFO and update period, GPU where the runtime has one and the CPU
   otherwise.
6. **A turn is a cut**, exactly as before: the stretch is finalized where the new voice began and
   the next one starts there, `preroll` does not reach back across it, and `segment` commits as
   `speaker` when the next final result belongs to another voice. A turn needs the new voice to
   speak alone for 0.4 s: an answer over the other voice, or a short one, is no turn, which is
   what keeps an "mm" from cutting the line. A grey line carries the speaker
   the recognition result named, so it no longer changes name when it is committed. Qwen Cloud
   and OpenAI Realtime name no speaker, so their lines get the voice that covers most of the
   line's time: the time a line starts sits before the turn, and named the previous voice.
7. **The name is cosmetic and optional.** `prefs.Speakers` is off by default; the line shows
   `locales.SpeakerName`, the export prefixes the same, and an unknown voice shows nothing. When
   the diarizer stops during a session (it fell 30 s behind, or its process ended), the lines after
   it show nothing either, and the reason shows under the setting.
   Voices are numbered in the order they are first heard, not by the model's speaker slot. A line
   is translated as one side of a conversation only once a second voice has been heard, and the
   prompt carries no number, so it stays the same when the voice changes.
8. **CAM++ is gone**: its model entry, the `embed` subcommand and the embedding tracker are
   removed rather than kept as a fallback.

## Consequences

- 107 MB more on disk, plus about 20 MB of runtime. The first load takes seconds (about 15 on this
  Mac, more on the first Windows start); it runs once right after the download, so the first
  session does not wait for it. While it loads, the last 15 s of audio is kept and replayed when it
  is ready.
- A turn is labelled within about a second, against CAM++'s two windows, and the words are split
  where the voice changed rather than a second late.
- **Overlapping speech is still not separated.** One mixed stream cannot be split by any
  diarization; both voices at once stay one line with the previous name.
- **A long session can still swap two similar voices.** A longer FIFO (376 frames, cache 188,
  update 144) keeps them apart better, but it costs 1.5 times the CPU, which falls behind real time
  on a 2019 laptop CPU, and six times the GPU time with Vulkan on a GTX 1650, so the model's own
  sizes stay.
- **Apple's recognition is still left out**: its audio never reaches the app, so macOS with Apple's
  recognition shows no names.
- **Windows arm64 has no archive to download**: NVIDIA's only one needs CUDA, so it gets no
  speaker names until they ship a CPU build (NVIDIA/NeMo-Speech.cpp#118); the setting does not
  appear there. Linux x64 (Plasma, Vulkan on a GTX 1650) and Windows x64 (Vulkan) were tried in
  the app; Windows x64 also through `tomoru-asr diarize` with the CPU.

## Evidence

- `app/internal/asr/diarize/diarize_test.go`: speaker events map to cuts at their times, several
  turns in one poll each get their own, a repeated speaker is not a turn, and voices are numbered
  in the order they are heard; while loading, the newest 15 s is kept; a diarizer that ends leaves
  later lines without a speaker and keeps its reason (`TestEndedDiarizerLeavesNoSpeaker`).
- `app/internal/models/archive_test.go`: the archive's libraries are unpacked and the rest is not,
  the mirrors are tried in mirror order, and deleting the model takes the directory with it.
- `app/internal/segment/segment_test.go`: `TestSpeakerTurn`, `TestSpeakerKeepsSentence`,
  `TestSpeakerTurnKeepsVolatileOnce` (the grey line is committed once, not once per result),
  `TestSpeakerLost` (a lost diarizer ends the old voice's line instead of keeping its number).
- `app/internal/asr/batch/speaker_test.go`: a turn finalizes the stretch and starts another, and
  the first voice gets a name without a cut.
- `app/internal/translate/translate_test.go`, `app/internal/history/history_test.go`,
  `app/internal/ui/subtitle/subtitle_test.go` (the capsule is drawn only once a line is
  committed, and only when a second voice has spoken).
- A 16 s two-speaker sample through `tomoru-asr diarize` on this Mac (CPU, `chunk 9`, `right 4`):
  speaker 1 at 1.21 s, speaker 2 at 9.10 s, matching the segments the model reports on its own.
  The three-podcast numbers above are the author's, from the pull request.
- Cache sizes: a local `tomoru-bench` build with the diarizer wired in (not in the repo), live on
  this Mac with Metal, 300 s each of `en-podcast-lex`, `zh-podcast-roundtable` and
  `ja-podcast-coten`, gives the right number on 69% of lines with the model's sizes and 79% with
  FIFO 376, cache 188, update 144. `nemo-speech diarize` on 300 s of
  `zh-podcast-roundtable` takes 214 s against 323 s on an i5-9300H CPU, and 32 s against 194 s with
  Vulkan on a GTX 1650.
- Streaming lookup: a local bench build with the diarizer on Metal ran 300 s each of the same three
  podcasts through the real services. With Qwen Cloud, 278 lines, the voice at a line's start
  names 65% of them right and the voice covering most of the line 71%; with OpenAI Realtime
  (`gpt-live-transcribe`), 250 lines, 65% against 77%.
- Reading segments only when the frame count moves: 20 minutes of the four podcasts through
  `tomoru-asr diarize` with Metal take 2.0 s of CPU instead of 5.0, with the same 103 turns.
