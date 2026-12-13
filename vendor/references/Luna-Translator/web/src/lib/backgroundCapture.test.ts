import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { watchBackgroundCapture, type BackgroundCapture } from '@simultrans/ui-shared/src/lib/backgroundCapture'

function deferredPause() {
  let complete: (paused: boolean) => void = () => {}
  const paused = new Promise<boolean>(resolve => { complete = resolve })
  return { paused, complete }
}

function setup(capture: BackgroundCapture | null) {
  const document = Object.assign(new EventTarget(), { visibilityState: 'visible' as DocumentVisibilityState })
  const page = new EventTarget()
  const pauseActive = vi.fn(() => capture)
  const dispose = watchBackgroundCapture(document, page, pauseActive)
  const change = (visibilityState: DocumentVisibilityState) => {
    document.visibilityState = visibilityState
    document.dispatchEvent(new Event('visibilitychange'))
  }
  const exit = () => page.dispatchEvent(new Event('pagehide'))
  return { change, dispose, exit, pauseActive }
}

beforeEach(() => vi.useFakeTimers())
afterEach(() => vi.useRealTimers())

describe('background capture', () => {
  it('waits for the microphone to pause and resumes the same capture on return', async () => {
    const { paused, complete } = deferredPause()
    const resume = vi.fn(async (canResume: () => boolean) => canResume())
    const expire = vi.fn()
    const { change, pauseActive, dispose } = setup({ paused, resume, expire })

    change('hidden')
    expect(pauseActive).toHaveBeenCalledTimes(1)
    change('visible')
    expect(resume).not.toHaveBeenCalled()
    complete(true)
    await vi.advanceTimersByTimeAsync(0)
    expect(resume).toHaveBeenCalledTimes(1)
    await vi.advanceTimersByTimeAsync(60_000)
    expect(expire).not.toHaveBeenCalled()
    dispose()
  })

  it('keeps a manually paused or inactive session paused', async () => {
    const { change, dispose, pauseActive } = setup(null)
    change('hidden')
    change('visible')
    await vi.advanceTimersByTimeAsync(60_000)
    expect(pauseActive).toHaveBeenCalledTimes(1)
    expect(vi.getTimerCount()).toBe(0)
    dispose()
  })

  it('expires the grace period even if a background timer was throttled', async () => {
    const resume = vi.fn(async () => true)
    const expire = vi.fn()
    const { change, dispose } = setup({ paused: Promise.resolve(true), resume, expire })
    change('hidden')
    vi.setSystemTime(Date.now() + 60_001)
    change('visible')
    await vi.advanceTimersByTimeAsync(0)
    expect(expire).toHaveBeenCalledTimes(1)
    expect(resume).not.toHaveBeenCalled()
    dispose()
  })

  it('expires a capture that stays in the background', async () => {
    const resume = vi.fn(async () => true)
    const expire = vi.fn()
    const { change, dispose } = setup({ paused: Promise.resolve(true), resume, expire })
    change('hidden')
    await vi.advanceTimersByTimeAsync(60_000)
    change('visible')
    expect(expire).toHaveBeenCalledTimes(1)
    expect(resume).not.toHaveBeenCalled()
    dispose()
  })

  it('cancels recovery when the page is left while the microphone is still pausing', async () => {
    const { paused, complete } = deferredPause()
    const resume = vi.fn(async () => true)
    const expire = vi.fn()
    const { change, dispose, exit } = setup({ paused, resume, expire })

    change('hidden')
    change('visible')
    exit()
    complete(true)
    await vi.advanceTimersByTimeAsync(60_000)
    expect(resume).not.toHaveBeenCalled()
    expect(expire).not.toHaveBeenCalled()
    dispose()
  })

  it('retries a resume interrupted by another brief tab switch', async () => {
    const delayed = deferredPause()
    const resume = vi.fn(async (canResume: () => boolean) => canResume()).mockImplementationOnce(() => delayed.paused)
    const expire = vi.fn()
    const { change, dispose, pauseActive } = setup({ paused: Promise.resolve(true), resume, expire })

    change('hidden')
    change('visible')
    await vi.advanceTimersByTimeAsync(0)
    const [canResume] = resume.mock.calls[0]
    change('hidden')
    expect(canResume()).toBe(false)
    change('visible')
    delayed.complete(false)
    await vi.advanceTimersByTimeAsync(0)
    expect(resume).toHaveBeenCalledTimes(2)
    expect(pauseActive).toHaveBeenCalledTimes(1)
    dispose()
  })
})
