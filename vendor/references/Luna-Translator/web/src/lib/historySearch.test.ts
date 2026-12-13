import { describe, expect, it, vi } from 'vitest'
import {
  countMatches, findMatchRanges, formatSeekTime, normalizeSearchQuery, searchSegments,
  seekToSegment, segmentSeekSeconds, splitHighlightedParts, totalMatchCount, type SearchSegment,
} from './historySearch'

const segments: SearchSegment[] = [
  { id: 'a', key: 'a', sessionId: 's1', startMs: 0, source: 'Welcome to the Budget meeting', translations: { zh: '欢迎参加预算会议' } },
  { id: 'b', key: 'b', sessionId: 's1', startMs: 65_500, source: '下一项是预算审批', translations: { en: 'Next is budget approval' } },
  { id: 'c', key: 'c', sessionId: 's1', source: 'No timing here', translations: {} },
]

describe('query normalization and matching', () => {
  it('matches the Greek final sigma case-insensitively', () => {
    expect(findMatchRanges('ΟΣ', 'ΟΣ')).toEqual([[0, 2]])
    expect(findMatchRanges('λόγος', 'ΛΌΓΟΣ')).toEqual([[0, 5]])
    expect(findMatchRanges('ΛΌΓΟΣ', 'λόγος')).toEqual([[0, 5]])
  })

  it('keeps the end inside the original text when lower-casing expands a character', () => {
    const text = 'İstanbul'
    expect(findMatchRanges(text, 'i')).toEqual([[0, 1]])
    expect(findMatchRanges(text, 'i\u0307stanbul')).toEqual([[0, text.length]])
    expect(text.slice(...findMatchRanges(text, 'stan')[0])).toBe('stan')
  })

  it('matches multi-word queries across repeated spaces and newlines', () => {
    const text = 'Next   budget\n\n  approval, budget approval'
    const ranges = findMatchRanges(text, 'budget  approval')
    expect(ranges.map(([a, b]) => text.slice(a, b))).toEqual(['budget\n\n  approval', 'budget approval'])
  })

  it('trims, collapses whitespace and lower-cases', () => {
    expect(normalizeSearchQuery('  Hello   WORLD ')).toBe('hello world')
    expect(normalizeSearchQuery('   ')).toBe('')
  })

  it('matches Latin text case-insensitively', () => {
    expect(countMatches('Budget budget BUDGET', 'bUdGeT')).toBe(3)
  })

  it('matches CJK text', () => {
    expect(findMatchRanges('预算会议和预算审批', '预算')).toEqual([[0, 2], [5, 7]])
  })

  it('returns no ranges for blank queries or text', () => {
    expect(findMatchRanges('abc', '  ')).toEqual([])
    expect(findMatchRanges('', 'a')).toEqual([])
  })

  it('maps offsets back when lower-casing changes length', () => {
    const [range] = findMatchRanges('İstanbul x', 'x')
    expect('İstanbul x'.slice(...range)).toBe('x')
  })

  it('does not overlap matches', () => {
    expect(countMatches('aaaa', 'aa')).toBe(2)
  })
})

describe('splitHighlightedParts', () => {
  it('splits into plain and matching parts preserving original case', () => {
    expect(splitHighlightedParts('The Budget is set', 'budget')).toEqual([
      { text: 'The ', match: false }, { text: 'Budget', match: true }, { text: ' is set', match: false },
    ])
  })

  it('returns one plain part without a match and none for empty text', () => {
    expect(splitHighlightedParts('hello', 'zzz')).toEqual([{ text: 'hello', match: false }])
    expect(splitHighlightedParts('', 'a')).toEqual([])
  })

  it('handles CJK matches at the edges', () => {
    expect(splitHighlightedParts('预算会议', '预算')).toEqual([{ text: '预算', match: true }, { text: '会议', match: false }])
  })
})

describe('searchSegments', () => {
  it('matches source and translated text across scripts', () => {
    const matches = searchSegments(segments, 'budget')
    expect(matches.map(m => m.segment.id)).toEqual(['a', 'b'])
    expect(totalMatchCount(matches)).toBe(2)
    expect(searchSegments(segments, '预算').map(m => m.segment.id)).toEqual(['a', 'b'])
  })

  it('returns an empty list for a blank query and for no match', () => {
    expect(searchSegments(segments, '   ')).toEqual([])
    expect(searchSegments(segments, 'quantum')).toEqual([])
    expect(totalMatchCount([])).toBe(0)
  })
})

describe('seek time', () => {
  it('converts a segment start to seconds from the audio start', () => {
    expect(segmentSeekSeconds(65_500)).toBe(65.5)
    expect(segmentSeekSeconds(65_500, 5_000)).toBe(60.5)
    expect(segmentSeekSeconds(1_000, 5_000)).toBe(0)
  })

  it('returns null when timing is missing or invalid', () => {
    expect(segmentSeekSeconds(undefined)).toBeNull()
    expect(segmentSeekSeconds(-1)).toBeNull()
    expect(segmentSeekSeconds(Number.NaN)).toBeNull()
  })

  it('invokes the seek callback with seconds when timing and audio exist', () => {
    const onSeek = vi.fn()
    expect(seekToSegment(segments[1], true, onSeek)).toBe(true)
    expect(onSeek).toHaveBeenCalledWith(65.5, segments[1])
  })

  it('does not seek without audio or without segment timing', () => {
    const onSeek = vi.fn()
    expect(seekToSegment(segments[1], false, onSeek)).toBe(false)
    expect(seekToSegment(segments[2], true, onSeek)).toBe(false)
    expect(onSeek).not.toHaveBeenCalled()
  })
})

describe('formatSeekTime', () => {
  it('formats mm:ss and h:mm:ss', () => {
    expect(formatSeekTime(0)).toBe('00:00')
    expect(formatSeekTime(65.9)).toBe('01:05')
    expect(formatSeekTime(3600)).toBe('1:00:00')
    expect(formatSeekTime(3725)).toBe('1:02:05')
    expect(formatSeekTime(-3)).toBe('00:00')
  })
})
