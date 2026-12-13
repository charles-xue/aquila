import { describe, expect, it } from 'vitest'
import { historySearchSegments } from './finishedSessionData'
import { searchSegments } from './historySearch'

const row = (over: Record<string, unknown>) => ({ id: 'r', source: '', translations: {}, ...over }) as never

describe('historySearchSegments', () => {
  const rows = [
    row({ id: 'a1', side: 'a', startMs: 1000, source: 'hello', translations: { en: 'hello' } }),
    row({ id: 'b1', side: 'b', source: 'world', translations: {} }),
    row({ id: 'u1', startMs: 0, source: 'orphan row', translations: {} }),
  ]

  it('maps sessions per side, keeps unassigned rows and only sets startMs when stored', () => {
    const segments = historySearchSegments(rows, ['s1', 's2'], false)
    expect(segments.map(s => [s.id, s.sessionId])).toEqual([['a1', 's1'], ['b1', 's2'], ['u1', 's1']])
    expect(segments[0].startMs).toBe(1000)
    expect('startMs' in segments[1]).toBe(false)
    expect(searchSegments(segments, 'orphan').map(m => m.segment.id)).toEqual(['u1'])
  })

  it('gives duplicate fallback ids unique keys and ignores invalid startMs', () => {
    const segments = historySearchSegments([
      row({ id: 'multilingual-row-0', side: 'a', startMs: 1000 }),
      row({ id: 'multilingual-row-0', side: 'b', startMs: Number.NaN }),
      row({ id: 'n', startMs: -5 }),
    ], ['s1', 's2'], false)
    expect(new Set(segments.map(s => s.key)).size).toBe(3)
    expect(segments.map(s => 'startMs' in s)).toEqual([true, false, false])
  })

  it('uses the displayed source text, never hidden replacement characters', () => {
    const [segment] = historySearchSegments([row({ id: 'x', source: 'bud\uFFFDget  plan' })], ['s1'], false)
    expect(segment.source).toBe('budget plan')
    expect(searchSegments([segment], 'budget plan')).toHaveLength(1)
  })

  it('has no audio session for meeting rows', () => {
    expect(historySearchSegments([row({ id: 'm', startMs: 5 })], ['s1'], true)[0].sessionId).toBe('')
  })
})
