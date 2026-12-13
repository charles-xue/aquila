// Pure helpers for in-session keyword search in saved session history.

export type SearchSegment = {
  id: string
  /** Unique within a session (ids may repeat, e.g. fallback ids on both duo sides); used for lookup and playback keys. */
  key: string
  /** Audio session that holds this segment's recording (used for seeking). */
  sessionId: string
  /** Offset from the start of the recording in ms; undefined when the record did not store timing. */
  startMs?: number
  source: string
  /** Translated text by language code. */
  translations: Record<string, string>
}

export type TextPart = { text: string; match: boolean }

export type SegmentMatch = {
  segment: SearchSegment
  /** Number of query occurrences across source and translations. */
  count: number
}

/** Trim, collapse whitespace and lower-case. Returns '' for a blank query. */
export function normalizeSearchQuery(query: string): string {
  return foldCase(query.trim().replace(/\s+/g, ' '))
}

/** Lower-case and fold the Greek final sigma, so the same fold gives the same result for a whole string or char by char. */
function foldCase(text: string): string {
  return text.toLowerCase().replace(/ς/g, 'σ')
}

/**
 * Case-insensitive match ranges ([start, end) in UTF-16 units of the original text).
 * Both sides are normalized the same way: lower-cased, and every whitespace run collapsed to one space.
 * Each folded code unit remembers the original index it came from, so ranges map back exactly: lower-casing
 * can expand a character into several units ('İ' -> 'i̇') and a whitespace run covers several original units.
 */
export function findMatchRanges(text: string, query: string): Array<[number, number]> {
  const needle = normalizeSearchQuery(query)
  if (!needle || !text) return []
  let folded = ''
  const origin: number[] = []
  let index = 0
  let inSpace = false
  for (const char of text) {
    if (/\s/.test(char)) {
      if (!inSpace) {
        folded += ' '
        origin.push(index)
      }
      inSpace = true
    } else {
      inSpace = false
      const lower = foldCase(char)
      for (let i = 0; i < lower.length; i += 1) origin.push(index)
      folded += lower
    }
    index += char.length
  }
  origin.push(text.length)
  const ranges: Array<[number, number]> = []
  let from = 0
  while (from <= folded.length - needle.length) {
    const at = folded.indexOf(needle, from)
    if (at < 0) break
    const start = origin[at]
    // End = first original index after the last matched character (skips the rest of an expansion / whitespace run).
    const lastOrigin = origin[at + needle.length - 1]
    let next = at + needle.length
    while (next < origin.length && origin[next] <= lastOrigin) next += 1
    const end = next < origin.length ? origin[next] : text.length
    if (ranges.length > 0 && start < ranges[ranges.length - 1][1]) {
      from = at + 1
      continue
    }
    ranges.push([start, end])
    from = at + needle.length
  }
  return ranges
}

export function countMatches(text: string, query: string): number {
  return findMatchRanges(text, query).length
}

/** Split text into plain and matching parts, for rendering matches with <mark>. */
export function splitHighlightedParts(text: string, query: string): TextPart[] {
  const ranges = findMatchRanges(text, query)
  if (ranges.length === 0) return text ? [{ text, match: false }] : []
  const parts: TextPart[] = []
  let cursor = 0
  for (const [start, end] of ranges) {
    if (start > cursor) parts.push({ text: text.slice(cursor, start), match: false })
    parts.push({ text: text.slice(start, end), match: true })
    cursor = end
  }
  if (cursor < text.length) parts.push({ text: text.slice(cursor), match: false })
  return parts
}

/** Segments with at least one match in source or translations, in original order. */
export function searchSegments(segments: readonly SearchSegment[], query: string): SegmentMatch[] {
  if (!normalizeSearchQuery(query)) return []
  const matches: SegmentMatch[] = []
  for (const segment of segments) {
    const count = [segment.source, ...Object.values(segment.translations)]
      .reduce((sum, text) => sum + countMatches(text || '', query), 0)
    if (count > 0) matches.push({ segment, count })
  }
  return matches
}

export function totalMatchCount(matches: readonly SegmentMatch[]): number {
  return matches.reduce((sum, match) => sum + match.count, 0)
}

/** Seek position in seconds from the audio start, or null when the segment has no usable timing. */
export function segmentSeekSeconds(startMs: number | undefined, audioOffsetMs = 0): number | null {
  if (typeof startMs !== 'number' || !Number.isFinite(startMs) || startMs < 0) return null
  const offset = Number.isFinite(audioOffsetMs) ? audioOffsetMs : 0
  return Math.max(0, startMs - offset) / 1000
}

/** mm:ss, or h:mm:ss from one hour. */
export function formatSeekTime(seconds: number): string {
  const total = Math.max(0, Math.floor(Number.isFinite(seconds) ? seconds : 0))
  const h = Math.floor(total / 3600)
  const m = Math.floor((total % 3600) / 60)
  const s = total % 60
  const pad = (n: number) => String(n).padStart(2, '0')
  return h > 0 ? `${h}:${pad(m)}:${pad(s)}` : `${pad(m)}:${pad(s)}`
}

/**
 * Seek to a segment: calls onSeek(seconds, segment) only when audio is available and the segment has timing.
 * Returns whether a seek happened.
 */
export function seekToSegment(
  segment: SearchSegment,
  audioAvailable: boolean,
  onSeek: (seconds: number, segment: SearchSegment) => void,
): boolean {
  const seconds = audioAvailable ? segmentSeekSeconds(segment.startMs) : null
  if (seconds === null) return false
  onSeek(seconds, segment)
  return true
}
