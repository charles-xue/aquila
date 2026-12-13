import { useState, type KeyboardEvent, type ReactElement, type ReactNode } from 'react'
import { useAppLanguage } from '../lib/AppLanguageProvider'
import {
  formatSeekTime, normalizeSearchQuery, searchSegments, seekToSegment, segmentSeekSeconds, splitHighlightedParts,
  totalMatchCount, type SearchSegment,
} from '../lib/historySearch'

type Translate = (source: string) => string

function Highlighted({ text, query }: { text: string; query: string }) {
  return (
    <>
      {splitHighlightedParts(text, query).map((part, index) => (
        part.match ? <mark key={index} className="history-search-mark">{part.text}</mark> : <span key={index}>{part.text}</span>
      ))}
    </>
  )
}

/**
 * Segment timestamp: a seek button when the session audio is available, plain text otherwise,
 * nothing when the record stored no timing.
 */
export function segmentTimestampElement(
  segment: SearchSegment,
  audioAvailable: boolean,
  onSeek: (seconds: number, segment: SearchSegment) => void,
  translate: Translate,
): ReactElement | null {
  const seconds = segmentSeekSeconds(segment.startMs)
  if (seconds === null) return null
  const time = formatSeekTime(seconds)
  if (!audioAvailable) return <span className="history-search-time history-search-time--static">{time}</span>
  return (
    <button
      type="button"
      className="history-search-time"
      aria-label={translate('从 {time} 开始播放').replace('{time}', time)}
      onClick={() => seekToSegment(segment, true, onSeek)}
    >{time}</button>
  )
}

export function SegmentTimestamp({ segment, audioAvailable, onSeek }: {
  segment: SearchSegment
  audioAvailable: boolean
  onSeek: (seconds: number, segment: SearchSegment) => void
}) {
  const { translate } = useAppLanguage()
  return segmentTimestampElement(segment, audioAvailable, onSeek, translate)
}

/**
 * Keyword search for a saved session. While the query is empty the normal transcript (children) is shown;
 * otherwise only matching segments are listed with highlights (nothing is listed when there are no matches).
 * Mount with a key per session so the query resets when the session changes.
 */
export function HistorySearch({ segments, hasAudio, onSeek, children }: {
  segments: readonly SearchSegment[]
  hasAudio: (sessionId: string) => boolean
  onSeek: (seconds: number, segment: SearchSegment) => void
  children: ReactNode
}) {
  const { translate } = useAppLanguage()
  const [query, setQuery] = useState('')
  return <HistorySearchView {...{ segments, hasAudio, onSeek, children, query, setQuery, translate }} />
}

/** Presentational part (state and translation injected) so it can be exercised without a DOM. */
export function HistorySearchView({ segments, hasAudio, onSeek, children, query, setQuery, translate }: {
  segments: readonly SearchSegment[]
  hasAudio: (sessionId: string) => boolean
  onSeek: (seconds: number, segment: SearchSegment) => void
  children: ReactNode
  query: string
  setQuery: (query: string) => void
  translate: Translate
}) {
  const active = normalizeSearchQuery(query) !== ''
  const matches = searchSegments(segments, query)
  const total = totalMatchCount(matches)
  if (segments.length === 0) return <>{children}</>

  const onKeyDown = (event: KeyboardEvent<HTMLInputElement>) => {
    if (event.key === 'Escape' && query) {
      event.preventDefault()
      setQuery('')
    }
  }
  const countText = total === 1 ? translate('1 处匹配') : translate('{count} 处匹配').replace('{count}', String(total))

  return (
    <>
      <div className="history-search" role="search">
        <label className="history-search-label">
          <span className="history-search-label-text">{translate('搜索本次会话')}</span>
          <input
            type="search"
            className="history-search-input"
            value={query}
            placeholder={translate('搜索原文或译文')}
            autoComplete="off"
            onChange={event => setQuery(event.target.value)}
            onKeyDown={onKeyDown}
          />
        </label>
        {query && (
          <button type="button" className="history-search-clear" aria-label={translate('清除搜索')} onClick={() => setQuery('')}>×</button>
        )}
        {active && <p className="history-search-count" role="status">{total > 0 ? countText : translate('没有找到匹配内容')}</p>}
      </div>
      {!active ? children : matches.length > 0 && (
        <ol className="history-search-results">
          {matches.map(({ segment }) => (
              <li key={segment.key} className="history-search-result">
                {segmentTimestampElement(segment, hasAudio(segment.sessionId), onSeek, translate)}
                <div className="history-search-text">
                  {segment.source && <p className="history-search-source" dir="auto"><Highlighted text={segment.source} query={query} /></p>}
                  {Object.entries(segment.translations).map(([language, text]) => text.trim() ? (
                    <p key={language} className="history-search-translation" lang={language} dir="auto"><Highlighted text={text} query={query} /></p>
                  ) : null)}
                </div>
              </li>
          ))}
        </ol>
      )}
    </>
  )
}
