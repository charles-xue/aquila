import { Children, isValidElement, type ReactElement, type ReactNode } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { describe, expect, it, vi } from 'vitest'
import { AppLanguageProvider } from '../lib/AppLanguageProvider'
import type { SearchSegment } from '../lib/historySearch'
import { HistorySearchView, SegmentTimestamp, segmentTimestampElement } from './HistorySearch'

const segments: SearchSegment[] = [
  { id: 'a', key: 'a', sessionId: 's1', startMs: 65_500, source: 'Budget meeting', translations: { zh: '预算会议' } },
  { id: 'b', key: 'b', sessionId: 's1', source: 'No timing', translations: {} },
]
const translate = (source: string) => source
const noop = () => {}

function view(query: string, extra: Partial<Parameters<typeof HistorySearchView>[0]> = {}) {
  return HistorySearchView({
    segments, hasAudio: () => true, onSeek: noop, query, setQuery: noop, translate, children: <p>NORMAL</p>, ...extra,
  })
}
const html = (node: ReactNode) => renderToStaticMarkup(<AppLanguageProvider initialLanguage="zh-CN">{node}</AppLanguageProvider>)

/** Depth-first search of an element tree, expanding hook-free function components. */
function find(node: ReactNode, predicate: (element: ReactElement<any>) => boolean): ReactElement<any> | null {
  let found: ReactElement<any> | null = null
  Children.forEach(node, child => {
    if (found || !isValidElement(child)) return
    const element = child as ReactElement<any>
    if (predicate(element)) { found = element; return }
    const inner = typeof element.type === 'function' && !(element.type as { prototype?: object }).prototype?.isReactComponent
      ? (element.type as (props: unknown) => ReactNode)(element.props) : (element.props as { children?: ReactNode }).children
    found = find(inner, predicate)
  })
  return found
}

describe('HistorySearchView', () => {
  it('shows the normal transcript for an empty query', () => {
    const out = html(view(''))
    expect(out).toContain('NORMAL')
    expect(out).not.toContain('history-search-results')
  })

  it('highlights matches with <mark> and shows the count', () => {
    const out = html(view('BUDGET'))
    expect(out).toContain('<mark class="history-search-mark">Budget</mark>')
    expect(out).not.toContain('NORMAL')
    expect(out).toContain('1 处匹配')
  })

  it('shows the no-match message without rendering an empty list', () => {
    const out = html(view('zzz'))
    expect(out).toContain('没有找到匹配内容')
    expect(out).not.toContain('<ol')
    expect(out).not.toContain('NORMAL')
  })

  it('clears on Escape and on the clear button', () => {
    const setQuery = vi.fn()
    const tree = view('budget', { setQuery })
    const preventDefault = vi.fn()
    find(tree, e => e.type === 'input')!.props.onKeyDown({ key: 'Escape', preventDefault })
    expect(setQuery).toHaveBeenLastCalledWith('')
    expect(preventDefault).toHaveBeenCalled()
    setQuery.mockClear()
    find(tree, e => e.props.className === 'history-search-clear')!.props.onClick()
    expect(setQuery).toHaveBeenCalledWith('')
    setQuery.mockClear()
    find(tree, e => e.type === 'input')!.props.onKeyDown({ key: 'a', preventDefault })
    expect(setQuery).not.toHaveBeenCalled()
  })

  it('calls onSeek with the right seconds when a result timestamp is clicked', () => {
    const onSeek = vi.fn()
    const button = find(view('budget', { onSeek }), e => e.props.className === 'history-search-time')!
    expect(button.props['aria-label']).toBe('从 01:05 开始播放')
    button.props.onClick()
    expect(onSeek).toHaveBeenCalledWith(65.5, segments[0])
  })

  it('keeps the timestamp as plain text in results when audio is unavailable', () => {
    const out = html(view('budget', { hasAudio: () => false }))
    expect(out).toContain('history-search-time--static">01:05</span>')
    expect(out).not.toContain('<button type="button" class="history-search-time"')
  })
})

describe('segment timestamp', () => {
  it('is a seek button with audio, plain text without, and absent without stored timing', () => {
    const onSeek = vi.fn()
    const button = segmentTimestampElement(segments[0], true, onSeek, translate)!
    expect(button.type).toBe('button')
    button.props.onClick()
    expect(onSeek).toHaveBeenCalledWith(65.5, segments[0])
    expect(segmentTimestampElement(segments[0], false, onSeek, translate)!.type).toBe('span')
    expect(segmentTimestampElement(segments[1], true, onSeek, translate)).toBeNull()
    expect(html(<SegmentTimestamp segment={segments[0]} audioAvailable onSeek={onSeek} />)).toContain('>01:05</button>')
  })
})
