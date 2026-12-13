import { describe, expect, it } from 'vitest'
import { archivedPlaybackTrack, translatedPlaybackRange } from './finishedAudioPlayback'
import type { MultilingualShowcaseRow } from './multilingualShowcase'

const input = new Blob([new Uint8Array(46)], { type: 'audio/wav' })
const modelInput = new Blob([new Uint8Array(48)], { type: 'audio/wav' })

describe('archivedPlaybackTrack', () => {
  it('plays input.wav when no processed model input exists', () => {
    expect(archivedPlaybackTrack({ input }, undefined, true)).toBe(input)
    expect(archivedPlaybackTrack({ input, modelInput: new Blob([new Uint8Array(44)]) }, undefined, true)).toBe(input)
  })

  it('does not substitute raw input on other deployments', () => {
    expect(archivedPlaybackTrack({ input }, undefined, false)).toBeUndefined()
  })

  it('prefers processed model input when available and does not mislabel source as translation', () => {
    expect(archivedPlaybackTrack({ input, modelInput }, undefined, true)).toBe(modelInput)
    expect(archivedPlaybackTrack({ input, modelInput }, 'en', true)).toBeUndefined()
  })
})

describe('translatedPlaybackRange', () => {
  const row = (outputAudioStarts: Record<string, number>): MultilingualShowcaseRow => ({
    id: 'whole', source: 'original', translations: { en: 'translated' }, startMs: 0,
    committed: true, outputAudioStarts, outputAudioEnds: {},
  })

  it('uses the complete language track when the aggregate Community row has no segment offsets', () => {
    expect(translatedPlaybackRange([row({})], 0, 'en')).toEqual({ startMs: 0, fullTrack: true })
  })

  it('retains the translated time range when segment offsets are available', () => {
    expect(translatedPlaybackRange([row({ en: 1250 }), row({ en: 2100 })], 0, 'en'))
      .toEqual({ startMs: 1250, endMs: 2100, fullTrack: false })
  })
})
