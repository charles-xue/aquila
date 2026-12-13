# ADR 008: Windows and surfaces

[中文](008-windows-and-surfaces_zh.md)

Date: 2026-11-21. Status: accepted.

## Context

These decisions lived in code comments until the code stopped carrying comments. They cover the
desktop entry (`app/main.go`, `app/osversion_*.go`) and the UI surfaces: `ui/shell`,
`ui/settings`, `ui/guide`, `ui/overlay`, `ui/subtitle`, `ui/imagecard`, `ui/panel` and
`ui/shared`. What [architecture](../architecture.md), [the design system](../design-system.md),
[scenes](../scenes.md) and [image translation](../image-translation.md) already say is not
repeated here.

## Decision

### App and shell

1. `main` (`app/main.go`) starts the app with the regular activation policy until the first-run
   guide is done, rather than switching to it later. Switched to once in front, macOS leaves the
   app out of the apps it goes back to, and an answered permission prompt gives the front to the
   app before, often System Settings. The guide still takes the front back with `nav.Focus()`
   once `Asking` or `ScreenAsking` turns off (`guide/permission.go`, `guide/picture.go`).
2. `main` opens Settings when the app is started again (`OnSecondInstance`, and `OnActivate`,
   since macOS asks the running app to reopen instead of starting a second one), because the menu
   bar icon may be hidden behind the notch.
3. `main` writes llama-server's log to a file of its own, apart from `tomoru.log`, as it says much.
4. `osVersion` (`app/osversion_windows.go`) names the system Windows 11 from build 22000, because
   Windows 11 still reports version 10.0.
5. `Launch` (`shell/shell.go`) does not start translating when the system opened the app at login
   (`WasOpenedAtLogin`), whatever the settings say: the user has not asked for subtitles yet.
6. `openTrayMenu` (`shell/tray.go`) sets the tray menu only for the right-click popup and removes
   it after, because a tray icon with a menu opens it on a left click too, and the left click opens
   the panel.
7. `OpenPanel` (`shell/nav.go`) also opens the panel from a button in the overlay, and the overlay
   shows translating's state as a notice (`notice`, `overlay/overlay.go`), because the eye is on
   the subtitles and the menu bar icon may be out of sight: macOS hides status items behind the
   notch, and capturing adds a recording indicator that takes more room.
8. `ShowSettingsPage` (`shell/nav.go`) makes the settings window's title buttons light on Linux
   with `SetGTKCSS`. GTK draws them in the theme's color, dark in a light theme, whatever the
   window's, and here they sit on the night.
9. `ShowGuide` (`shell/nav.go`) hides the system title bar on Windows, whose title bar is white,
   and the guide draws its own on the paper under the window controls; the window is `TitleBar`
   (`guide/guide.go`) taller for it.

### Settings

10. `modelsFolder` (`settings/engines.go`) and `export` (`settings/history.go`) call
    `mygo.Dialog.Open` and `mygo.Dialog.Save` on a goroutine and send the result back with
    `mygo.RunOnMain`. Both block until the user answers, and the main thread draws.

### First-run guide

11. `stepButton` (`guide/guide.go`): Allow calls `RequestAccess`, which starts recording, and stays
    disabled while the system asks, because macOS asks for System Audio Recording only when the
    engine first records. The app shows no prompt of its own.
12. `permission` (`guide/permission.go`) checks the audio permission every 1.5 s while it is not
    granted, because the user may answer the system's prompt after the request stopped waiting.
    Turned on in System Settings it takes effect once the app is reopened, so a denied permission
    offers Reopen.
13. `part` (`guide/guide.go`) has a step's parts rise in, never slide: the step's room scrolls and
    would cut a part coming in from the side. The step before goes at once, so the two never show
    over each other.
14. `modelOption` (`guide/engines.go`) makes a model's download button an icon, named in its
    tooltip: the guide's column is narrow, and a label would wrap the model's name and needs in a
    long language. The same button resumes a stopped download; the progress under the name says so.
15. `keycaps` (`guide/shortcuts.go`) lights a modifier while it is held, from the window's
    modifier state, but the key only once the shortcut fires: the registered global shortcut takes
    the key before the window sees it.
16. `tryStep` (`guide/try.go`) starts translating as the step shows. Going back stops it; going on
    leaves it running, so the guide ends with subtitles on.

### Overlay

17. `windowOptions` (`overlay/overlay.go`) makes a window that covers the work area plus `below`,
    and the subtitle block is laid out on that canvas. On macOS and Linux, `place` (`overlay/fit.go`)
    then fits the window to what it draws: the column's width, from the topmost line, notice or
    toolbar down to the block, its height in 40 pt steps so changing text rarely resizes it. With
    nothing drawn it stays around the block at opacity 0. A Wayland window stays on the whole
    canvas instead (26); on GNOME the app is an X11 window under XWayland and is fitted as on macOS.
    The screenshot picker (⌘⇧5) takes a window wherever it has a layer
    under the pointer, transparent or not, and captures all of it; MyGo draws a window into one
    layer, so a window over the whole screen was picked on every click, and gave the whole screen,
    while a window at opacity 0 is passed over (2026-11-23). Hovering stays fitted, as the
    picker's pointer resting on the subtitles makes them hovered. A drag moves the window first,
    in `moveAhead` before the frame lays out, so the block's place in the window holds: moved after
    the frame, the window carried a frame drawn for where it had been, and the block shook. The captions column takes the canvas's height, not the window's: a line's place in
    its parent then holds when the window's top moves, where with the window's height it slid from
    the old place (a position transition), a flash at each hover. `anchorBottomLeft`
    (`overlay/fit_darwin.go`) sets the `contentsGravity` of MyGo's `CAMetalLayer` to `topLeft`,
    the bottom left on screen as the layer is flipped: until the frame for a new size draws, the
    last one stays in place instead of stretching to it. The window holds still while it has a child window
    (the panel, a tooltip), which AppKit moves with it. It stays within the canvas, so many
    sentences can't make it taller than the screen, as a window sized to its text once did.
    On GNOME, mutter does not focus a new window that a window kept above covers by more than 60%
    (`window_would_mostly_be_covered_by_always_above_window`, src/core/window.c), whatever its
    type, and the shell posts "… is ready" instead: a window over the whole work area covered
    every new window opened from another app (#185, 2026-11-30). On KWin, a layer surface taller
    than the screen was centered on it, 40 px above where the subtitles were laid out. Windows
    keeps the whole window: its screenshot tool was not measured.
18. `windowOptions` sets `DisableFullScreen` with `SetVisibleOnAllWorkspaces`, which MyGo turns
    into an auxiliary of other apps' full-screen Spaces (egoist/mygo#309), the way macOS documents
    for showing over them.
19. `toolWindow` (`overlay/window_windows.go`) makes the overlay a tool window
    (`WS_EX_TOOLWINDOW`) before it first shows. Chromium's browsers and Electron apps stop drawing
    under a window they deem opaque (`IsWindowVisibleAndFullyOpaque`, ui/gfx/win/hwnd_util.cc) and
    can't see DirectComposition's transparency; a drag in the overlay brought it to the front and
    turned a video under it black (2026-10-28). A tool window is passed over, and stays out of
    Alt+Tab.
20. `toolWindow` (`overlay/window_linux.go`) calls `gtk_window_set_accept_focus(false)`: an X11
    window manager gives the keyboard to a window clicked in, or to the one left when another
    closes, so the subtitles would take it from the video and Tomoru's other windows would open
    behind them. Clicks and drags still arrive.
21. `hasGlass` (`overlay/glass_darwin.go`) looks up `NSGlassEffectView` on first use behind a
    `sync.Once`, not at the program's start, when AppKit is not loaded yet. `holdGlass`
    (`overlay/overlay.go`) keeps a 1 pt clear glass at the window's corner from its first frame:
    on macOS 26, once a process has a window hidden from capture (`sharingType = none`), glass
    added to a window already on screen draws black on the display, though screenshots show it
    right, unless a glass view has stayed in that window since. So with Hide from capture on, the
    adjust frame was black (#175). Measured with AppKit and MyGo windows outside Tomoru
    (2026-11-28): setting `sharingType` again, hiding and showing the window, changing its alpha
    or opacity and redrawing do not bring the glass back; glass in the window from its first frame
    keeps later glass right, and removing it lets the black back. The glass at 1 pt is not seen.
22. `watchPointer` (`overlay/handles.go`) polls the cursor every 50 ms, because a window that lets
    clicks through hears no pointer. The block takes the mouse only once the pointer rests on it
    for 400 ms and it shows something, so passing by does nothing. Where the pointer is seen only
    over the app's own windows (`pointerUnseen`, Wayland), the overlay asks the engine to follow it
    while translating (`watch-pointer`: GNOME Shell through Tomoru's extension, KWin through a
    script, #192) and
    polls that position instead, so locked subtitles show their lock there as elsewhere. Until the
    engine follows it (another Wayland desktop, or the extension not installed or not loaded yet),
    the unlocked block takes the mouse while it shows something and trusts its own hover. A Wayland
    window is told when the pointer leaves, so its hover lasts as long as the pointer is on the block,
    resting or not. XWayland does not tell an X11 window that the pointer left for a Wayland one, so
    there the hover ends once the pointer is still for 3 s. Locked, it can't show the lock, and the
    subtitles pass every click through as elsewhere: a zone around the lock that took the mouse to
    see the pointer also swallowed clicks there (#227). The first-run guide and Subtitle style offer to
    install the extension on GNOME, since a GNOME Shell extension loads only at login.
23. `watchPointer` parks while nothing can be grabbed: its ticker stops until `View` or
    `SetLocked` wakes it, and the window ignores the mouse with no input region, since an empty
    region still has MyGo follow every mouse move on macOS and poll at each system tick on Windows.
    Idle at 50 ms the app used 1.4% of a core, parked 0.0% (2026-11-20). Parking ignores the mouse
    before clearing the region, and waking sets the region before taking the mouse: ignoring wins
    over the region and no region is the whole window, so the other order would take every click
    for a moment.
24. `capsule` (`overlay/handles.go`) shades the toolbar 12% more than the block: the system's glass
    lightens a pane as thin as a capsule more, all of it curved rim. At the block's shade the
    toolbar measured (160, 154, 167) to the block's (134, 125, 145) (2026-10-21).
25. `sceneMenu` (`overlay/handles.go`) marks the menu with `assets.Chevron`, not a "▾". Where the
    system font lacks the glyph, a fallback font's taller line set the languages higher than the
    scene's name (Noto Sans on Linux, #100).
26. `follow` (`overlay/handles.go`) moves and resizes while the handle is `Dragged()`, not
    `Pressed()`: a press ends as the pointer leaves the element, which a narrow side handle,
    following a frame behind, does at once. A Wayland window is told the pointer's place relative to
    itself, so `cursor` adds the window's place, and `around` (`overlay/fit.go`) keeps it on the whole
    canvas: under a window that moves with the block, the events already sent carry the old place,
    and the block trailed the pointer at half its speed and the resize shook (Hyprland 0.57.2,
    2026-12-05: a 200 pt move moved the block 97 pt fitted and 200 pt on the canvas; Plasma 6.8.2,
    2026-12-06: 100 and 200 px, the block drawn at the same place). Under XWayland (GNOME) X11 gives
    the place on the screen and the window stays fitted: the whole canvas kept new windows from
    getting focus (17, #185), and the added place moved the subtitles to another screen (#227).
27. `fades` (`overlay/overlay.go`) animates colors only (`Colors: true`). A transition animates
    position too unless told otherwise, and the controls trailed the dragged block.
28. `View` (`overlay/overlay.go`) keeps the block at the height it had when hovered, or while the
    lock shows, and clips new text at its top, so the toolbar or the lock stays under the pointer.
29. `View` builds the toolbar every frame, unseen when not hovered: MyGo delivers a menu's choice
    only in a frame that builds its button, and the scene menu reaches below the block, where
    leaving the block ends the hover before the choice.
30. `notePill` (`overlay/overlay.go`) comes and goes only through a blur, because the system's
    glass under it does not scale. Its place moves with its width, so it stays centred as it grows.

### Subtitles

31. `presets` (`subtitle/subtitle.go`) are one family list per font for every platform: macOS's,
    then Windows's, then Linux's Noto CJK, the first with the glyph drawing it. Windows and Linux
    have no rounded CJK font, so the system font draws Rounded there.
32. `Scheme` (`subtitle/subtitle.go`) puts the color on the translation, the original white or
    grey, because the translation is what people read.
33. `Visible` (`subtitle/subtitle.go`), with one sentence at a time, keeps the previous
    translation, dimmed, while the next sentence is recognized: it is not that sentence's
    translation. A committed line shows its draft until its streamed translation is done, since the
    stream starts shorter than the draft and would shrink the line to a few words.
34. `Failure` (`subtitle/subtitle.go`) says the service is not answering only for a timeout, a
    stall or a failed connection (`net.OpError`). Go's HTTP client wraps every failure as a
    `net.Error`, a bad URL's too.
35. `Align` (`subtitle/subtitle.go`) offers lines starting on the left for live text: the words
    come in at a fixed place and lines don't shift as they grow, as the BBC asks of live subtitles.
    Centred looks like a film's.
36. `Draw` (`subtitle/subtitle.go`) puts the newest sentence at the bottom, where the eye rests,
    the older ones fainter above it. Nothing moves but by as much as the text grows, as roll-up
    live captions go: a new line pushes those above up smoothly, those farther up a moment later,
    as Apple Music's lyrics do, and only up and down. A finished sentence wraps in lines of about
    the same length, as films' subtitles do; one still coming wraps as it comes.
37. `Draw` shows a sentence still being recognized as one line that rolls ("…" and its newest
    words), not as a second line filling word by word.
38. `line` (`subtitle/subtitle.go`) tags each line with its language, so that Han characters take
    that language's glyphs and Japanese reads as Japanese in a Chinese UI.
39. `edgeShader` (`subtitle/subtitle.go`) draws the outline and the shadow from the glyphs'
    coverage in one shader pass. Drawing the text again for each offset costs a run of glyphs a
    copy and notches the outline's corners.
40. `gpuOnly` (`subtitle/subtitle.go`) skips the edge in MyGo's in-memory renderer, as in tests,
    which runs a shader pixel by pixel; there the text shows as it is.

### Image card, panel and names

41. `Translated` (`shared/translation.go`), which the image card and the selection translation
    window share, parses GitHub Flavored Markdown without math: a dialogue's dollars are money.
42. `lines` (`shared/translation.go`) keeps a translation's line breaks as two trailing spaces,
    not a backslash, which would show as the text streams in; code blocks are left alone.
43. `foot` (`panel/panel.go`) puts Quit in the panel's footer, apart from Pause in its header, so
    that nobody quits by mistake.
44. `CloudName` (`shared/names.go`) is "Index-Translate 35B", named by its size as the local models
    are, without "cloud": it is free, the default and only in the cloud. Its other sizes say cloud
    (`locales.EngineCloudSize`), as local models share them.
45. `SourceMenu` (`shared/status.go`) is a native menu, as macOS's pop-up buttons are: it is not
    cut off by the window, and scrolls when the apps are many.
46. On Linux the picture card, its full picture and the selection translation window are
    `Transparent` with a `CornerRadius` of `kit.RadiusCard` (`shared/panel.go`): MyGo cuts a
    window's corners there only when it is transparent and undecorated, while macOS and Windows 11
    round these panels themselves. On Linux they have no shadow.

## Consequences

Much of the overlay depends on how MyGo and each window system treat a transparent window that
lets clicks through; a MyGo upgrade or a new desktop is checked on screen with another app in
front. The guide relies on macOS's own permission prompts and relaunch, which
are only tested by hand.

## Evidence

- `app/internal/ui/overlay/overlay_test.go`: `TestWindowOverFullScreen`, `TestFitsDrawing`, `TestToolbarLine`,
  `TestInputRegion`, `TestParks`, `TestWakesWatcher`, `TestSceneMenu`, `TestUnlock`.
- `app/internal/ui/subtitle/subtitle_test.go`: `TestVisible`, `TestFailure`, `TestBalance`.
- `app/internal/ui/shared/names_test.go`: the engines' names, `CloudName` among them.
