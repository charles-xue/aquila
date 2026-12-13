/**
 * Keyboard shortcuts for the live showcase.
 *
 * The page installs one global `keydown` handler. The decision lives here so
 * the focus guards (typing in a field, an open dialog, a focused button) can be
 * exercised by unit tests instead of only by the browser.
 */

/** Fields where a letter key belongs to the field, never to a shortcut. */
export const SHOWCASE_TYPING_SELECTOR =
  'input, textarea, select, [contenteditable]:not([contenteditable="false"]), [role="textbox"], [role="combobox"], [role="slider"]'

/** Controls that already react to Enter/Space themselves. */
export const SHOWCASE_ACTIVATION_SELECTOR = 'button, a, summary, [role="button"]'

/** Overlays that own the keyboard while they are open. */
export const SHOWCASE_DIALOG_SELECTOR = 'dialog[open], [role="dialog"], [role="alertdialog"], [role="listbox"]'

export type ShowcaseShortcut = 'mode' | 'start' | 'mute' | 'pause' | 'complete' | 'leave'

/** The keyboard fields the guards read from a `KeyboardEvent`. */
export type ShowcaseKeyEvent = {
  key: string
  defaultPrevented?: boolean
  repeat?: boolean
  isComposing?: boolean
  keyCode?: number
  ctrlKey?: boolean
  altKey?: boolean
  metaKey?: boolean
}

/** The subset of `Element.closest` the guards need, which keeps tests DOM-free. */
export type ShowcaseShortcutTarget = { closest(selector: string): unknown } | null

export type ShowcaseKeyState = {
  status: string
  welcome: boolean
  finished: boolean
  terminal: boolean
  busy: boolean
  restoreHeader: boolean
  controlDisabled: boolean
  pauseDisabled: boolean
  duoEntryAllowed: boolean
  homeModes: boolean
  mode: string
}

export type ShowcaseShortcutContext = {
  event: ShowcaseKeyEvent
  target: ShowcaseShortcutTarget
  state: ShowcaseKeyState
  modalOpen?: boolean
  guest?: boolean
  backHidden?: boolean
  settingsOpen?: boolean
  shareDialogOpen?: boolean
  documentHidden?: boolean
  starting?: boolean
}

export function isTypingTarget(target: ShowcaseShortcutTarget): boolean {
  return Boolean(target?.closest(SHOWCASE_TYPING_SELECTOR))
}

export function isActivationTarget(target: ShowcaseShortcutTarget): boolean {
  return Boolean(target?.closest(SHOWCASE_ACTIVATION_SELECTOR))
}

/**
 * Map a key press to a showcase action, or `null` when the press must be left
 * to the browser. Modifier presses, key repeat, IME composition, typing in a
 * field, focused controls, open dialogs and hidden pages all resolve to `null`.
 */
export function resolveShowcaseShortcut(context: ShowcaseShortcutContext): ShowcaseShortcut | null {
  const { event, state } = context
  if (event.defaultPrevented || event.repeat || event.isComposing || event.keyCode === 229
    || event.ctrlKey || event.altKey || event.metaKey
    || context.guest || context.backHidden || context.settingsOpen || context.shareDialogOpen
    || context.documentHidden || context.starting || context.modalOpen) return null
  if (state.status === 'connecting' || state.status === 'processing'
    || (state.restoreHeader && state.busy)) return null
  if (isTypingTarget(context.target)) return null
  const key = event.key.toLowerCase()
  // Enter/Space on a focused control retain their native activation behavior.
  if ((key === 'enter' || key === ' ') && isActivationTarget(context.target)) return null
  if (key === 's' && state.duoEntryAllowed && !state.homeModes && !state.busy && !state.finished) return 'mode'
  if (key === 'enter' && state.welcome && !state.finished && !state.controlDisabled && !state.busy) return 'start'
  if (key === 'm' && state.status === 'recording' && !state.finished) return 'mute'
  if (key === ' ' && state.status === 'recording' && !state.finished && !state.pauseDisabled) return 'pause'
  if (key === 'e' && state.status === 'recording' && !state.finished) return 'complete'
  if (key === 'q' && !state.busy && (state.finished || state.terminal)) return 'leave'
  return null
}
