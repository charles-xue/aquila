import type { MultilingualOutput } from '@simultrans/ui-shared/src/hooks/useMultilingualRealtimeSession'
import type { TimedTranscriptSegment } from '@simultrans/ui-shared/src/types/history'
import {
  combinePlaybackStatuses,
  hasShowcaseContent,
  type ShowcasePlaybackStatus,
  type ShowcaseTranscriptRow,
  type ShowcaseTranslationPlaybackFragment,
} from '@simultrans/ui-shared/src/lib/showcaseRows'
import { groupTimedTranscriptSentences } from '@simultrans/ui-shared/src/lib/transcript'
// 活行非主语言只显示最近一截：与 App 同一份实现（含泰文 / 阿拉伯文附标不悬空）。
import { latestLineTail } from '@simultrans/core/textJoin'

export type MultilingualShowcaseRow = {
  /** Unique key of the matching history search segment (ids can repeat across duo sides). */
  searchKey?: string
  /** Known turn language for script-aware source rendering (conversation). */
  sourceLanguage?: string
  id: string
  source: string
  startMs: number
  committed: boolean
  playbackCommitted?: boolean
  atomicLiveRow?: boolean
  translations: Record<string, string>
  translationPlaybackFragments?: Record<string, ShowcaseTranslationPlaybackFragment[]>
  outputAudioStarts: Record<string, number>
  outputAudioEnds: Record<string, number>
  playing?: boolean
  /** 主语言译文的播放状态（未读 / 阅读中 / 已读 / 跳过）；无 TTS 段落信息时缺省。 */
  playbackStatus?: ShowcasePlaybackStatus
}

export type DuoShowcaseBubble = MultilingualShowcaseRow & {
  side: 'a' | 'b'
  layoutLanguage?: string
  sourceLanguage: string
  targetLanguages: string[]
}

/** 时间只用于交错两路；每路保持分段器的顺序，不能按可变的子行时间重新排序。 */
export function mergeDuoSpeakerRows(left: DuoShowcaseBubble[], right: DuoShowcaseBubble[]): DuoShowcaseBubble[] {
  const rows: DuoShowcaseBubble[] = []
  let a = 0
  let b = 0
  while (a < left.length && b < right.length) {
    rows.push(left[a].startMs <= right[b].startMs ? left[a++] : right[b++])
  }
  return [...rows, ...left.slice(a), ...right.slice(b)]
}

/** 每侧选择自己的完整语言布局；旧记录只展示实际保存了该语言的行。 */
export function selectDuoLanguageLayouts(bubbles: DuoShowcaseBubble[], leftLanguage: string, rightLanguage: string) {
  const selected = bubbles.filter((bubble) => {
    const language = bubble.side === 'a' ? leftLanguage : rightLanguage
    if (bubble.layoutLanguage) return bubble.layoutLanguage === language
    return Boolean(bubble.translations[language]?.trim())
      || (!Object.values(bubble.translations).some(text => text.trim()) && Boolean(bubble.source))
  })
  return mergeDuoSpeakerRows(selected.filter(row => row.side === 'a'), selected.filter(row => row.side === 'b'))
}

export type MultilingualSemanticLayouts = Record<string, ShowcaseTranscriptRow[]>

function playbackFragmentsForDisplayedText(
  fragments: ShowcaseTranslationPlaybackFragment[] | undefined,
  displayedText: string,
) {
  if (!fragments) return undefined
  const fullText = fragments.map((fragment) => fragment.text).join('')
  if (fullText === displayedText) return fragments
  const visibleTail = displayedText.startsWith('…') ? displayedText.slice(1) : displayedText
  if (!visibleTail || !fullText.endsWith(visibleTail)) return undefined

  const projected: ShowcaseTranslationPlaybackFragment[] = []
  const visibleStart = fullText.length - visibleTail.length
  let offset = 0
  for (const fragment of fragments) {
    const fragmentEnd = offset + fragment.text.length
    if (fragmentEnd > visibleStart) {
      projected.push({
        ...fragment,
        text: fragment.text.slice(Math.max(0, visibleStart - offset)),
      })
    }
    offset = fragmentEnd
  }
  if (displayedText.startsWith('…')) {
    // 省略号跟随首个可见片段的状态，不然灰色行前面会顶着一个黑色「…」。
    const leadStatus = projected[0]?.status
    projected.unshift({ text: '…', playing: false, ...(leadStatus ? { status: leadStatus } : {}) })
  }
  return projected
}

function latestOutputText(output?: MultilingualOutput) {
  const pairs = output?.vadTranscriptPairs || []
  for (let index = pairs.length - 1; index >= 0; index -= 1) {
    if (pairs[index].translation.trim()) return pairs[index].translation
  }
  return output?.modelOutputTranslation || output?.translation || ''
}

function createSemanticFallbackLookup(fallbackRows: MultilingualShowcaseRow[]) {
  const byId = new Map<string, { row: MultilingualShowcaseRow; index: number }>()
  fallbackRows.forEach((row, index) => {
    if (!byId.has(row.id)) byId.set(row.id, { row, index })
  })
  return (row: ShowcaseTranscriptRow | undefined) => {
    if (!row) return undefined
    let first = byId.get(row.id)
    // Match an exact id or colon-delimited parent, retaining the first row in input order.
    for (let end = row.id.indexOf(':'); end !== -1; end = row.id.indexOf(':', end + 1)) {
      const candidate = byId.get(row.id.slice(0, end))
      if (candidate && (!first || candidate.index < first.index)) first = candidate
    }
    return first?.row
  }
}

export function buildPrimaryDrivenMultilingualRows(
  targetLanguages: string[],
  primaryLanguage: string,
  layouts: MultilingualSemanticLayouts,
  fallbackRows: MultilingualShowcaseRow[],
  outputs: Record<string, MultilingualOutput>,
): MultilingualShowcaseRow[] {
  const primaryRows = layouts[primaryLanguage] || []
  const primaryAudioRange = createTranslationAudioRangeLookup(outputs[primaryLanguage])
  const findFallbackRow = createSemanticFallbackLookup(fallbackRows)
  const rows: MultilingualShowcaseRow[] = primaryRows.length > 0
    ? primaryRows.map((row, index) => {
      const fallback = findFallbackRow(row)
      const prefix = `${primaryLanguage}\u001f`
      const segmentIds = row.translationPlaybackFragments?.flatMap(({ segmentId }) => segmentId
        ? [segmentId.startsWith(prefix) ? segmentId.slice(prefix.length) : segmentId] : []) || []
      const range = primaryAudioRange(segmentIds, row.translation)
      // A semantic child must not inherit its entire VAD parent's audio.
      // If a TTS unit contains several displayed sentences, replay that actual
      // unit in full; do not invent word-level timestamps by character ratio.
      const exactFallback = fallback?.translations[primaryLanguage] === row.translation ? fallback : undefined
      const primaryAudioStart = range?.startMs ?? exactFallback?.outputAudioStarts[primaryLanguage]
      const primaryAudioEnd = range?.endMs ?? exactFallback?.outputAudioEnds[primaryLanguage]
      const oneSided = hasShowcaseContent(row.source) !== hasShowcaseContent(row.translation)
      return {
        id: `${primaryLanguage}:${row.id}`,
        source: row.source,
        startMs: row.startMs,
        committed: row.playbackCommitted ?? (!oneSided && Boolean(fallback?.committed || index < primaryRows.length - 1)),
        ...(row.playbackCommitted !== undefined ? { playbackCommitted: row.playbackCommitted } : {}),
        ...(row.atomicLiveRow ? { atomicLiveRow: true } : {}),
        translations: Object.fromEntries(targetLanguages.map((language) => [
          language,
          language === primaryLanguage ? row.translation : '',
        ])),
        ...(row.translationPlaybackFragments ? {
          translationPlaybackFragments: { [primaryLanguage]: row.translationPlaybackFragments },
        } : {}),
        outputAudioStarts: primaryAudioStart === undefined ? {} : { [primaryLanguage]: primaryAudioStart },
        outputAudioEnds: primaryAudioEnd === undefined ? {} : { [primaryLanguage]: primaryAudioEnd },
        playing: row.playing,
        ...(row.playbackStatus ? { playbackStatus: row.playbackStatus } : {}),
      }
    })
    : fallbackRows.map((row) => ({
      ...row,
      translations: Object.fromEntries(targetLanguages.map((language) => [
        language,
        language === primaryLanguage ? row.translations[language] || '' : '',
      ])),
      outputAudioStarts: row.outputAudioStarts[primaryLanguage] === undefined
        ? {}
        : { [primaryLanguage]: row.outputAudioStarts[primaryLanguage] },
      outputAudioEnds: row.outputAudioEnds[primaryLanguage] === undefined
        ? {}
        : { [primaryLanguage]: row.outputAudioEnds[primaryLanguage] },
    }))

  const latestRow = rows.at(-1)
  if (!latestRow) return rows
  const latestPrimarySemanticRow = primaryRows.at(-1)
  const latestPrimaryFallback = findFallbackRow(latestPrimarySemanticRow)
  for (const language of targetLanguages) {
    if (language === primaryLanguage) continue
    const latestSemanticRow = layouts[language]?.at(-1)
    const latestFallback = findFallbackRow(latestSemanticRow)
    if (
      latestPrimarySemanticRow?.atomicLiveRow
      && (latestPrimaryFallback
        ? latestFallback?.id !== latestPrimaryFallback.id
        : latestSemanticRow?.id !== latestPrimarySemanticRow.id)
    ) continue
    const latestTranslation = latestPrimarySemanticRow?.atomicLiveRow
      ? latestSemanticRow?.translation || ''
      : latestSemanticRow?.translation || latestOutputText(outputs[language])
    const displayedTranslation = latestLineTail(latestTranslation)
    latestRow.translations[language] = displayedTranslation
    const displayedFragments = playbackFragmentsForDisplayedText(
      latestSemanticRow?.translationPlaybackFragments,
      displayedTranslation,
    )
    if (displayedFragments) {
      latestRow.translationPlaybackFragments ||= {}
      latestRow.translationPlaybackFragments[language] = displayedFragments
    }
    const fallback = latestFallback || fallbackRows.at(-1)
    const audioStart = fallback?.outputAudioStarts[language]
    const audioEnd = fallback?.outputAudioEnds[language]
    if (audioStart !== undefined) latestRow.outputAudioStarts[language] = audioStart
    if (audioEnd !== undefined) latestRow.outputAudioEnds[language] = audioEnd
  }
  return rows
}

function validAudioOffset(value: unknown): value is number {
  return typeof value === 'number' && Number.isFinite(value) && value >= 0
}

function exactTTSAudioRange(segmentIds: string[], output?: MultilingualOutput) {
  const ids = [...new Set(segmentIds)]
  const ranges = ids.map(id => output?.audioRanges?.[id])
  if (!ranges.length || ranges.some(range => !range || !validAudioOffset(range.startMs) || !validAudioOffset(range.endMs) || range.endMs <= range.startMs)) return undefined
  return { startMs: Math.min(...ranges.map(range => range!.startMs)), endMs: Math.max(...ranges.map(range => range!.endMs)) }
}

function normalizeAudioRangeText(text: string) {
  return text.toLocaleLowerCase().replace(/[\p{P}\p{S}\s]+/gu, '')
}

function createTranslationAudioRangeLookup(output?: MultilingualOutput) {
  const sentences = output?.segments || []
  // Build legacy replay indexes only when an exact TTS range is missing.
  let indicesById: Map<string, number[]> | undefined
  let normalizedSentences: string[] | undefined
  let nextAudioStarts: (number | undefined)[] | undefined

  return (segmentIds: string[], translation: string) => {
    const exact = exactTTSAudioRange(segmentIds, output)
    if (exact || sentences.length === 0) return exact

    const indices = new Set<number>()
    if (segmentIds.length > 0) {
      if (!indicesById) {
        const indexById = new Map<string, number[]>()
        sentences.forEach((sentence, index) => {
          for (const id of [sentence.id, ...(sentence.memberIds || [])]) {
            const matches = indexById.get(id)
            if (!matches) indexById.set(id, [index])
            else if (matches.at(-1) !== index) matches.push(index)
          }
        })
        indicesById = indexById
      }
      for (const id of segmentIds) {
        for (const index of indicesById.get(id) || []) indices.add(index)
      }
    }

    if (indices.size === 0) {
      const normalizedTranslation = normalizeAudioRangeText(translation)
      if (!normalizedTranslation) return undefined
      normalizedSentences ??= sentences.map(sentence => normalizeAudioRangeText(sentence.text))
      // Repeated short phrases cannot identify a particular TTS unit by text.
      let foundContaining = false
      for (const text of normalizedSentences) {
        if (!text.includes(normalizedTranslation)) continue
        if (foundContaining) return undefined
        foundContaining = true
      }
      for (const [index, text] of normalizedSentences.entries()) {
        if (text && (normalizedTranslation.includes(text) || text.includes(normalizedTranslation))) indices.add(index)
        else if (indices.size > 0) break
      }
    }

    if (indices.size === 0) return undefined
    let startMs = Infinity
    let endMs = -Infinity
    let lastIndex = -1
    let hasEveryEnd = true
    for (const index of indices) {
      const { outputAudioStartMs, outputAudioEndMs } = sentences[index]
      if (!validAudioOffset(outputAudioStartMs)) return undefined
      startMs = Math.min(startMs, outputAudioStartMs)
      lastIndex = Math.max(lastIndex, index)
      if (validAudioOffset(outputAudioEndMs)) endMs = Math.max(endMs, outputAudioEndMs)
      else hasEveryEnd = false
    }
    if (hasEveryEnd) return { startMs, endMs }

    if (!nextAudioStarts) {
      nextAudioStarts = new Array(sentences.length)
      let nextStart: number | undefined
      for (let index = sentences.length - 1; index >= 0; index -= 1) {
        nextAudioStarts[index] = nextStart
        const start = sentences[index].outputAudioStartMs
        if (validAudioOffset(start)) nextStart = start
      }
    }
    return { startMs, endMs: nextAudioStarts[lastIndex] }
  }
}

type ShowcaseVadPair = MultilingualOutput['vadTranscriptPairs'][number]

function indexVadPairs(pairs: ShowcaseVadPair[]) {
  const byEpoch = new Map<number, ShowcaseVadPair>()
  const byId = new Map<string, ShowcaseVadPair>()
  for (const pair of pairs) {
    if (!byEpoch.has(pair.speechEpoch)) byEpoch.set(pair.speechEpoch, pair)
    if (!byId.has(pair.id)) byId.set(pair.id, pair)
  }
  return { byEpoch, byId }
}

export function buildMultilingualShowcaseRows(
  sourceText: string,
  sourceSegments: TimedTranscriptSegment[],
  targetLanguages: string[],
  outputs: Record<string, MultilingualOutput>,
): MultilingualShowcaseRow[] {
  const primaryOutput = outputs[targetLanguages[0]]
  const primaryPairs = primaryOutput?.vadTranscriptPairs || []
  const sourceSentences = groupTimedTranscriptSentences(sourceSegments)
  const outputSentences = Object.fromEntries(targetLanguages.map((language) => [
    language,
    groupTimedTranscriptSentences(outputs[language]?.segments || []),
  ]))
  const audioRanges = Object.fromEntries(targetLanguages.map((language) => [
    language,
    createTranslationAudioRangeLookup(outputs[language]),
  ]))
  const vadPairs = Object.fromEntries(targetLanguages.map((language) => [
    language,
    indexVadPairs(primaryPairs.length ? outputs[language]?.vadTranscriptPairs || [] : []),
  ]))
  const rowCount = Math.max(primaryPairs.length, sourceSentences.length, sourceText.trim() ? 1 : 0)

  return Array.from({ length: rowCount }, (_, index) => {
    const primaryPair = primaryPairs[index]
    const sourceSentence = sourceSentences[index]
    const primaryPlaybackStatus = primaryOutput && primaryPair
      ? combinePlaybackStatuses(primaryPair.translationSegmentIds.map((segmentId) => (
        primaryOutput.playingTranslationSegmentId === segmentId
          ? 'playing'
          : primaryOutput.settledTranslationSegments[segmentId] ?? 'pending'
      )))
      : undefined
    const outputAudioStarts: Record<string, number> = {}
    const outputAudioEnds: Record<string, number> = {}
    const translations = Object.fromEntries(targetLanguages.map((language) => {
      const output = outputs[language]
      const pair = primaryPair
        ? (primaryPair.speechEpoch
            ? vadPairs[language].byEpoch.get(primaryPair.speechEpoch)
            : vadPairs[language].byId.get(primaryPair.id))
        : output?.vadTranscriptPairs[index]
      const sentence = outputSentences[language][index]
      const fallbackSnapshot = rowCount === 1
        ? output?.modelOutputTranslation || output?.translation || ''
        : ''
      const translation = pair?.translation || (!primaryPair ? sentence?.text || fallbackSnapshot : '')
      const range = translation
        ? audioRanges[language](pair?.translationSegmentIds || [], translation)
        : undefined
      if (range) {
        outputAudioStarts[language] = range.startMs
        if (range.endMs !== undefined) outputAudioEnds[language] = range.endMs
      }
      return [language, translation]
    }))

    return {
      id: primaryPair?.id || sourceSentence?.id || `multilingual-row-${index}`,
      source: primaryPair?.source || sourceSentence?.text || (rowCount === 1 ? sourceText : ''),
      startMs: primaryPair?.sourceVadStartMs ?? primaryPair?.startMs ?? sourceSentence?.startMs ?? 0,
      committed: primaryPair?.committed ?? index < rowCount - 1,
      translations,
      outputAudioStarts,
      outputAudioEnds,
      playing: Boolean(
        primaryOutput?.playingTranslationSegmentId
        && primaryPair?.translationSegmentIds.includes(primaryOutput.playingTranslationSegmentId)
      ),
      ...(primaryPlaybackStatus ? { playbackStatus: primaryPlaybackStatus } : {}),
    }
  }).filter((row) => row.source || Object.values(row.translations).some(Boolean))
}

export function showcaseAudioEndMs(
  rows: MultilingualShowcaseRow[],
  rowIndex: number,
  language?: string,
) {
  const currentStart = language ? rows[rowIndex]?.outputAudioStarts[language] : rows[rowIndex]?.startMs
  if (typeof currentStart !== 'number' || !Number.isFinite(currentStart)) return undefined
  const explicitEnd = language ? rows[rowIndex]?.outputAudioEnds[language] : undefined
  if (validAudioOffset(explicitEnd) && explicitEnd > currentStart) return explicitEnd
  for (let index = rowIndex + 1; index < rows.length; index += 1) {
    const nextStart = language ? rows[index].outputAudioStarts[language] : rows[index].startMs
    if (typeof nextStart === 'number' && Number.isFinite(nextStart) && nextStart > currentStart) return nextStart
  }
  return undefined
}

export function featuredShowcaseRowId(rows: MultilingualShowcaseRow[]) {
  const latest = rows.at(-1)
  return latest?.playbackCommitted ? '' : latest?.id || ''
}

export function buildDuoShowcaseBubbles(
  side: 'a' | 'b',
  sourceLanguage: string,
  targetLanguages: string[],
  sourceText: string,
  sourceSegments: TimedTranscriptSegment[],
  outputs: Record<string, MultilingualOutput>,
): DuoShowcaseBubble[] {
  if (targetLanguages.length === 0) return []
  return buildMultilingualShowcaseRows(
    sourceText,
    sourceSegments,
    targetLanguages,
    outputs,
  ).map((row) => ({ ...row, side, sourceLanguage, targetLanguages }))
}

export function combineDuoStatus(left: string, right: string) {
  if (left === 'recording' || right === 'recording') return 'recording'
  if (left === 'connecting' || right === 'connecting') return 'connecting'
  if (left === 'processing' || right === 'processing') return 'processing'
  if (left === 'error' || right === 'error') return 'error'
  if (left === 'finished' || right === 'finished') return 'finished'
  return 'idle'
}

export function validateDuoMicrophones(leftDeviceId: string, rightDeviceId: string) {
  if (leftDeviceId === 'default' || rightDeviceId === 'default') return '请为甲、乙分别选择一支明确的麦克风。'
  if (leftDeviceId === rightDeviceId) return '甲、乙不能使用同一支麦克风。'
  return ''
}

export function validateDuoStereoMicrophone(deviceId: string) {
  return deviceId === 'default' ? '请选择一台明确的双声道接收器。' : ''
}

export function validateDuoOutputDevices(leftDeviceId: string, rightDeviceId: string, supported: boolean) {
  if (!supported) return '当前浏览器不支持分别选择甲、乙的输出设备。'
  if (leftDeviceId === 'default' || rightDeviceId === 'default') return '请为甲、乙分别选择一个明确的输出设备。'
  if (leftDeviceId === rightDeviceId) return '甲、乙不能使用同一个输出设备。'
  return ''
}
