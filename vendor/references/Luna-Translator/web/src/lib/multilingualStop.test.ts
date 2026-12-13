import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { HistoryAudioArchive } from '@simultrans/ui-shared/src/historyAudio'
import { useMultilingualRealtimeSession, type MultilingualRealtimeOptions } from '@simultrans/ui-shared/src/hooks/useMultilingualRealtimeSession'

// Exercise one mounted session. Mutable refs carry the streaming state without
// a renderer; the microphone and socket below are entirely local fixtures.
vi.mock('react', async (importOriginal) => ({
  ...await importOriginal<typeof import('react')>(),
  useEffect: (effect: import('react').EffectCallback) => effect(),
  useRef: <T,>(current: T) => ({ current }),
  useState: <T,>(initial: T | (() => T)) => [typeof initial === 'function' ? (initial as () => T)() : initial, () => undefined],
}))
vi.mock('@simultrans/ui-shared/src/audio', async (importOriginal) => ({
  ...await importOriginal<typeof import('@simultrans/ui-shared/src/audio')>(),
  createPCMStreamPlayer: async () => ({
    setMuted: vi.fn(), push: vi.fn(), close: async () => undefined,
  }),
}))

class SocketFixture {
  static OPEN = 1
  static current: SocketFixture
  readyState = SocketFixture.OPEN
  sent: (string | ArrayBuffer)[] = []
  onmessage?: (frame: { data: string }) => void
  constructor() { SocketFixture.current = this }
  send(frame: string | ArrayBuffer) { this.sent.push(frame) }
  close() { this.readyState = 3 }
  receive(event: object) { this.onmessage?.({ data: JSON.stringify(event) }) }
}

const start = async (overrides: Partial<MultilingualRealtimeOptions> = {}) => {
  let record: (pcm: ArrayBuffer) => void = () => undefined
  const onSessionRecorded = vi.fn<MultilingualRealtimeOptions['onSessionRecorded']>()
  const session = useMultilingualRealtimeSession({
    provider: 'demo', model: 'demo', sourceLanguage: 'en', targetLanguages: ['es'],
    effectiveVoiceClone: false, selectedVoice: '', deepFilterNet: false, qwen3ModelIntervalMs: 1000,
    vadLoudnessMode: 'frame_rms', vadLoudnessThresholdDbfs: -40, ready: true, notReadyReason: '',
    inputDeviceId: 'default', outputDeviceId: 'default', mutedLanguages: new Set(), refreshAudioDevices() {},
    onSessionRecorded,
    recorderFactory: async (onPCM) => {
      record = onPCM
      return {
        diagnostics: {
          capturePipeline: 'audio-worklet', capturePurpose: 'websocket-input', inputProcessing: 'raw',
          echoCancellation: null, noiseSuppression: null, autoGainControl: null, voiceIsolation: null,
        },
        stop: async () => undefined,
      }
    },
    ...overrides,
  })
  expect(await session.start()).toBeTruthy()
  return { session, socket: SocketFixture.current, record, onSessionRecorded }
}

const stopFrame = JSON.stringify({ type: 'stop' })
const spokenPCM = () => new Int16Array([1234, -1234]).buffer

describe('WebSocket turn completion', () => {
  beforeEach(() => {
    vi.useFakeTimers()
    vi.stubGlobal('window', { location: new URL('http://localhost'), setTimeout, clearTimeout, setInterval, clearInterval, addEventListener() {}, atob })
    vi.stubGlobal('WebSocket', SocketFixture)
  })
  afterEach(() => { vi.useRealTimers(); vi.unstubAllGlobals() })

  it('sends 1.2 seconds of zero PCM after captured speech and before stop', async () => {
    const { session, socket, record } = await start()
    record(spokenPCM())
    await session.stop()
    const [pcm, ...tail] = socket.sent.slice(1, -1)
    expect(pcm).toEqual(spokenPCM())
    expect(tail).toHaveLength(12)
    for (const frame of tail) expect(frame).toEqual(new ArrayBuffer(3200))
    expect(socket.sent.at(-1)).toBe(stopFrame)
  })

  it('does not send a second silent tail if pause already flushed speech', async () => {
    const { session, socket, record } = await start()
    record(spokenPCM())
    expect(await session.pause()).toBe(true)
    const beforeStop = socket.sent.slice()
    expect(beforeStop.length).toBeGreaterThan(2)
    await session.stop()
    expect(socket.sent).toEqual([...beforeStop, stopFrame])
  })

  it('omits the silent tail when capture permission is revoked', async () => {
    let revoke: () => void = () => undefined
    const { socket, record } = await start({ privacyGate: {
      ensureAuthorized: async () => true,
      captureAuthorization: () => () => true,
      subscribeInvalidated: (callback) => { revoke = callback; return () => undefined },
    } })
    record(spokenPCM())
    revoke()
    record(spokenPCM())
    expect(socket.sent.slice(1)).toEqual([spokenPCM(), stopFrame])
  })

  it('does not append silence at the server time limit', async () => {
    const { socket, record } = await start()
    record(spokenPCM())
    socket.receive({ type: 'session_ending', reason: 'session_time_limit' })
    expect(socket.sent.slice(1)).toEqual([spokenPCM(), stopFrame])
  })

  it('waits for final audio and the terminal session event after text completes', async () => {
    const { session, socket, onSessionRecorded } = await start()
    await session.stop()
    socket.receive({ type: 'translation_done', text: 'Última frase.', targetLanguage: 'es' })
    socket.receive({ type: 'translation_complete', targetLanguage: 'es' })
    expect(socket.readyState).toBe(SocketFixture.OPEN)
    expect(onSessionRecorded).not.toHaveBeenCalled()
    socket.receive({ type: 'audio', audio: 'AQACAA==', targetLanguage: 'es' })
    socket.receive({ type: 'state', state: 'finished', targetLanguage: 'es' })
    await vi.advanceTimersByTimeAsync(0)
    expect(socket.readyState).toBe(3)
    expect(onSessionRecorded).toHaveBeenCalledOnce()
    const archive: HistoryAudioArchive | undefined = onSessionRecorded.mock.calls[0]?.[1]
    expect(archive?.outputs?.es?.size).toBe(48)
  })
})
