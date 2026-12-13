import { describe, expect, it } from 'vitest'
import { buildConsumerHistoryInput, consumerSubtitleTrack, consumerHistorySubtitleCues, consumerHistorySubtitles, consumerHistoryTranscript } from './consumerHistory'
import { finishedSessionDataFromRecord } from './finishedSessionData'
import { searchSegments, totalMatchCount } from './historySearch'

function history(rows: Parameters<typeof buildConsumerHistoryInput>[0]['rows']) {
  return buildConsumerHistoryInput({
    sessionId: 'one:two:three', provider: 'demo', sourceLanguage: 'auto',
    targetLanguages: ['en', 'ja'], durationMs: 60_000, rows,
  })
}

describe('saved subtitle timelines', () => {
  it('stores independent solo tracks and exports the real timeline past the first ten seconds', () => {
    const fixture = history([{
      id: 'community-utterance', layoutLanguage: 'en', startMs: 0,
      source: 'Alpha. Beta.', translations: { en: 'One. Two. Three.' },
      subtitleTracks: {
        source: [{ text: 'Alpha.', startMs: 100, endMs: 2_000 }, { text: 'Beta.', startMs: 24_000, endMs: 26_000 }],
        translation: [{ text: 'One.', startMs: 1_000, endMs: 1_500 }, { text: 'Two.', startMs: 2_500, endMs: 3_000 }, { text: 'Three.', startMs: 28_000, endMs: 29_000 }],
      },
    }])
    expect(consumerHistorySubtitleCues(fixture, { content: 'bilingual' })).toEqual([
      { text: 'Alpha.', startMs: 100, endMs: 1_000 },
      { text: 'Alpha.\nOne.', startMs: 1_000, endMs: 1_500 },
      { text: 'Alpha.', startMs: 1_500, endMs: 2_000 },
      { text: 'Two.', startMs: 2_500, endMs: 3_000 },
      { text: 'Beta.', startMs: 24_000, endMs: 26_000 },
      { text: 'Three.', startMs: 28_000, endMs: 29_000 },
    ])
    expect(consumerHistorySubtitles(fixture, { content: 'source', format: 'srt' })).toContain('00:00:24,000 --> 00:00:26,000\nBeta.')
    expect(consumerHistorySubtitles(fixture, { content: 'translation', format: 'vtt' })).toContain('00:00:28.000 --> 00:00:29.000\nThree.')
  })

  it('saves conversation cue offsets without overwriting turn-local audio offsets or duplicating the source', () => {
    const fixture = history([
      { id: 'conversation-turn/one/whole-turn', source: 'English.', sourceLanguage: 'en', startMs: 0, subtitleStartMs: 0, translations: { ja: '英語。' } },
      { id: 'conversation-turn/two/whole-turn', source: '日本語。', sourceLanguage: 'ja', startMs: 0, subtitleStartMs: 22_000, translations: { en: 'Japanese.' } },
      { id: 'conversation-turn/three/whole-turn', source: 'Again.', sourceLanguage: 'en', startMs: 0, subtitleStartMs: 37_000, translations: { ja: 'もう一度。' } },
    ])
    expect(fixture.units.map(row => [row.startMs, row.sourceLanguage])).toEqual([[0, 'en'], [0, 'ja'], [0, 'en']])
    expect(consumerHistorySubtitleCues(fixture, { content: 'bilingual' }).map(cue => [cue.startMs, cue.text])).toEqual([
      [0, 'English.'], [22_000, '日本語。\nJapanese.'], [37_000, 'Again.'],
    ])
    expect(consumerHistorySubtitleCues(fixture, { content: 'translation' }).map(cue => cue.text)).toEqual(['Japanese.'])
    expect(consumerHistoryTranscript(fixture).translations.get('en')).toBe('Japanese.')
    const repeated = history([
      { id: 'conversation-turn/one/whole-turn', source: 'repeat', sourceLanguage: 'en', startMs: 0, subtitleStartMs: 0, translations: { ja: '一。' } },
      { id: 'conversation-turn/two/whole-turn', source: 'repeat', sourceLanguage: 'ja', startMs: 0, subtitleStartMs: 22_000, translations: { en: 'Two.' } },
    ])
    const view = finishedSessionDataFromRecord({ ...repeated, id: 'history', createdAt: '' })
    expect(totalMatchCount(searchSegments(view.searchSegments, 'repeat'))).toBe(2)

  })

  it('does not guess missing subtitle text or invent timestamps for older conversation turns', () => {
    const segments = [{ startMs: 5_000, endMs: 7_000, text: 'Hello.' }]
    expect(consumerSubtitleTrack('Hello. Goodbye.', segments)).toBeUndefined()
    expect(consumerSubtitleTrack('Hello.', segments)).toEqual(segments)
    const fixture = {
      ...history([]),
      id: 'legacy',
      createdAt: '',
      units: [
        { id: 'conversation-turn/one/whole-turn', startMs: 0, text: 'First translation.', source: '原文。', translations: { en: 'First translation.', ja: '原文。' } },
        { id: 'conversation-turn/two/whole-turn', startMs: 0, text: 'Second translation.', source: 'Second source.', translations: { en: 'Second source.', ja: 'Second translation.' } },
      ],
    }
    expect(consumerHistorySubtitleCues(fixture, { content: 'bilingual' })).toEqual([
      { startMs: 0, endMs: 10_000, text: '原文。\nFirst translation.\nSecond source.' },
    ])
    const view = finishedSessionDataFromRecord(fixture)
    expect(view.rowsByPrimaryLanguage.en.map(row => row.sourceLanguage)).toEqual(['ja', 'en'])
    expect(totalMatchCount(searchSegments(view.searchSegments, 'Second source.'))).toBe(1)
  })

  it('counts a copied source only once per logical row but retains independent occurrences and translations', () => {
    const input = history([
      { id: 'line', source: 'needle', startMs: 0, layoutLanguage: 'en', translations: { en: 'first' } },
      { id: 'line', source: 'needle', startMs: 0, layoutLanguage: 'ja', translations: { ja: 'second' } },
      { id: 'line', source: 'needle', startMs: 0, layoutLanguage: 'ko', translations: { ko: 'third' } },
      { id: 'another', source: 'needle', startMs: 3000, layoutLanguage: 'en', translations: { en: 'fourth' } },
    ])
    const data = finishedSessionDataFromRecord({ ...input, sessionId: 'solo', id: 'history', createdAt: '' })
    expect(totalMatchCount(searchSegments(data.searchSegments, 'needle'))).toBe(2)
    expect(searchSegments(data.searchSegments, 'needle')).toHaveLength(2)
    expect(totalMatchCount(searchSegments(data.searchSegments, 'second'))).toBe(1)
  })
})
