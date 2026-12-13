import { describe, expect, it } from 'vitest'
import {
  SHOWCASE_ACTIVATION_SELECTOR,
  SHOWCASE_TYPING_SELECTOR,
  isTypingTarget,
  resolveShowcaseShortcut,
  type ShowcaseKeyEvent,
  type ShowcaseKeyState,
  type ShowcaseShortcutContext,
  type ShowcaseShortcutTarget,
} from './showcaseShortcuts'

const idle: ShowcaseKeyState = {
  status: 'idle',
  welcome: true,
  finished: false,
  terminal: false,
  busy: false,
  restoreHeader: false,
  controlDisabled: false,
  pauseDisabled: false,
  duoEntryAllowed: true,
  homeModes: false,
  mode: 'solo',
}

const recording: ShowcaseKeyState = {
  ...idle,
  status: 'recording',
  welcome: false,
  busy: true,
}

function press(key: string, patch: Partial<ShowcaseKeyEvent> = {}): ShowcaseKeyEvent {
  return { key, ...patch }
}

/** A stand-in element that only matches one of the real guard selectors. */
function target(kind: 'typing' | 'activation'): ShowcaseShortcutTarget {
  return {
    closest(selector) {
      return (kind === 'typing' && selector === SHOWCASE_TYPING_SELECTOR)
        || (kind === 'activation' && selector === SHOWCASE_ACTIVATION_SELECTOR) ? {} : null
    },
  }
}

function resolve(
  event: ShowcaseKeyEvent,
  state: ShowcaseKeyState = recording,
  patch: Partial<ShowcaseShortcutContext> = {},
) {
  return resolveShowcaseShortcut({ event, target: null, state, ...patch })
}

describe('isTypingTarget', () => {
  it('covers every text-entry role the shortcuts must not steal', () => {
    for (const selector of ['input', 'textarea', 'select', '[contenteditable]', '[role="textbox"]', '[role="combobox"]', '[role="slider"]']) {
      expect(SHOWCASE_TYPING_SELECTOR).toContain(selector)
    }
    expect(isTypingTarget(target('typing'))).toBe(true)
    expect(isTypingTarget(target('activation'))).toBe(false)
    expect(isTypingTarget(null)).toBe(false)
  })
})

describe('resolveShowcaseShortcut', () => {
  it('mutes with M while a session is recording', () => {
    expect(resolve(press('m'))).toBe('mute')
    expect(resolve(press('M'))).toBe('mute')
  })

  it('does not mute outside a recording', () => {
    expect(resolve(press('m'), idle)).toBeNull()
    expect(resolve(press('m'), { ...recording, status: 'paused' })).toBeNull()
    expect(resolve(press('m'), { ...recording, finished: true })).toBeNull()
  })

  it('pauses and resumes with Space while recording', () => {
    expect(resolve(press(' '))).toBe('pause')
    expect(resolve(press(' '), { ...recording, pauseDisabled: true })).toBeNull()
  })

  it('starts with Enter on the welcome screen', () => {
    expect(resolve(press('Enter'), idle)).toBe('start')
    expect(resolve(press('Enter'), { ...idle, controlDisabled: true })).toBeNull()
    expect(resolve(press('Enter'), { ...idle, welcome: false })).toBeNull()
  })

  it('completes with E and leaves with Q', () => {
    expect(resolve(press('e'))).toBe('complete')
    expect(resolve(press('e'), { ...recording, finished: true })).toBeNull()
    expect(resolve(press('q'), { ...recording, status: 'finished', terminal: true, busy: false })).toBe('leave')
    expect(resolve(press('q'), recording)).toBeNull()
  })

  it('toggles the interpretation mode with S only where duo entry exists', () => {
    expect(resolve(press('s'), idle)).toBe('mode')
    expect(resolve(press('s'), { ...idle, duoEntryAllowed: false })).toBeNull()
    expect(resolve(press('s'), { ...idle, homeModes: true })).toBeNull()
  })

  it('never fires while typing in a field', () => {
    expect(resolve(press('m'), recording, { target: target('typing') })).toBeNull()
    expect(resolve(press(' '), recording, { target: target('typing') })).toBeNull()
    expect(resolve(press('e'), recording, { target: target('typing') })).toBeNull()
  })

  it('leaves Enter and Space to the focused control', () => {
    expect(resolve(press('Enter'), idle, { target: target('activation') })).toBeNull()
    expect(resolve(press(' '), recording, { target: target('activation') })).toBeNull()
    // Other keys still work when a control happens to be focused.
    expect(resolve(press('m'), recording, { target: target('activation') })).toBe('mute')
  })

  it('ignores modifier, repeat and IME composition presses', () => {
    expect(resolve(press('m', { ctrlKey: true }))).toBeNull()
    expect(resolve(press('m', { altKey: true }))).toBeNull()
    expect(resolve(press('m', { metaKey: true }))).toBeNull()
    expect(resolve(press('m', { repeat: true }))).toBeNull()
    expect(resolve(press('m', { isComposing: true }))).toBeNull()
    expect(resolve(press('m', { keyCode: 229 }))).toBeNull()
    expect(resolve(press(' ', { defaultPrevented: true }))).toBeNull()
  })

  it('yields to dialogs, the settings drawer and a hidden page', () => {
    expect(resolve(press('m'), recording, { modalOpen: true })).toBeNull()
    expect(resolve(press('m'), recording, { settingsOpen: true })).toBeNull()
    expect(resolve(press('m'), recording, { shareDialogOpen: true })).toBeNull()
    expect(resolve(press('m'), recording, { documentHidden: true })).toBeNull()
  })

  it('stays quiet for guests, during transitions and while a start is in flight', () => {
    expect(resolve(press('m'), recording, { guest: true })).toBeNull()
    expect(resolve(press('m'), { ...recording, status: 'connecting' })).toBeNull()
    expect(resolve(press('m'), { ...recording, status: 'processing' })).toBeNull()
    expect(resolve(press('m'), recording, { starting: true })).toBeNull()
    expect(resolve(press('m'), { ...recording, restoreHeader: true })).toBeNull()
  })
})
