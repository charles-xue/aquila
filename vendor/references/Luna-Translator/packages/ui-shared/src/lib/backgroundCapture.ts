const BACKGROUND_GRACE_MS = 60_000

export type BackgroundCapture = {
  paused: Promise<boolean>
  resume: (canResume: () => boolean) => Promise<boolean>
  expire: () => void
}

type BackgroundAttempt = {
  capture: BackgroundCapture
  deadline: number
  resuming: boolean
}

export function watchBackgroundCapture(
  document: Pick<Document, 'visibilityState' | 'addEventListener' | 'removeEventListener'>,
  page: Pick<Window, 'addEventListener' | 'removeEventListener'>,
  pauseActiveCapture: () => BackgroundCapture | null,
): () => void {
  let attempt: BackgroundAttempt | null = null
  let timer: ReturnType<typeof setTimeout> | undefined
  let visibilityChanges = 0
  const clear = () => {
    clearTimeout(timer)
    timer = undefined
    attempt = null
  }
  const expire = () => {
    const capture = attempt?.capture
    clear()
    capture?.expire()
  }
  const change = () => {
    const revision = ++visibilityChanges
    if (document.visibilityState === 'hidden') {
      if (attempt) return
      const capture = pauseActiveCapture()
      if (capture) {
        attempt = { capture, deadline: Date.now() + BACKGROUND_GRACE_MS, resuming: false }
        timer = setTimeout(expire, BACKGROUND_GRACE_MS)
      }
      return
    }
    const returning = attempt
    if (!returning) return
    if (Date.now() >= returning.deadline) { expire(); return }
    if (returning.resuming) return
    const canResume = () => attempt === returning && document.visibilityState === 'visible' && Date.now() < returning.deadline
    returning.resuming = true
    // A tab can return before the old recorder has finished shutting down.
    void returning.capture.paused.then(async paused => {
      if (!canResume()) return
      const resumed = paused && await returning.capture.resume(canResume)
      if (canResume() && (resumed || revision === visibilityChanges)) clear()
    }).catch(() => {
      if (attempt === returning) clear()
    }).finally(() => {
      returning.resuming = false
      if (attempt === returning && revision !== visibilityChanges && document.visibilityState === 'visible') change()
    })
  }
  document.addEventListener('visibilitychange', change)
  page.addEventListener('pagehide', clear)
  return () => {
    clear()
    document.removeEventListener('visibilitychange', change)
    page.removeEventListener('pagehide', clear)
  }
}
