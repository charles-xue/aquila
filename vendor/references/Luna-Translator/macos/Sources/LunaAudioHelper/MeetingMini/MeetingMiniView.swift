// 第21条 会议小窗: the 240×88 card. Its own small window (never a full-width click-catching panel like the
// island's): borderless, non-activating, never key, floating above normal windows on every Space including
// full-screen ones. Buttons work on the first click (acceptsFirstMouse); the rest of the card returns to the
// meeting on a click and moves the card on a drag.

import AppKit
import LunaAudioCore
import SwiftUI

final class MeetingMiniPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Order matters: isFloatingPanel resets the level, so set it first.
        isFloatingPanel = true
        level = .floating
        becomesKeyOnlyIfNeeded = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // Moved by MeetingMiniController (setFrameOrigin from the drag), never by the window server.
        isMovable = false
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        hidesOnDeactivate = false
        allowsToolTipsWhenApplicationIsInactive = true
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
        setAccessibilityLabel(Strings.text("会议小窗", .zhHans))
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class MeetingMiniHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct MeetingMiniView: View {
    @ObservedObject var model: MeetingMiniModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let vm = model.viewModel(at: context.date) {
                card(vm)
            } else {
                Color.clear
            }
        }
        .frame(width: MeetingMiniLayout.size.width, height: MeetingMiniLayout.size.height)
    }

    private func card(_ vm: MeetingMiniViewModel) -> some View {
        ZStack {
            // The card itself: click = 返回会议, drag = move (screen coordinates, so the moving window never skews it).
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(IslandTokens.background.opacity(0.92))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(IslandTokens.border, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { _ in model.onPressMoved?(NSEvent.mouseLocation) }
                    .onEnded { _ in model.onPressEnded?() })
                .help(vm.returnLabel)
                .accessibilityElement()
                .accessibilityLabel(vm.code.isEmpty ? vm.returnLabel : "\(vm.returnLabel) \(vm.code)")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { model.onReturn?() }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Circle().fill(IslandTokens.recording).frame(width: 7, height: 7)
                    Text(vm.code.isEmpty ? vm.returnLabel : vm.code)
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .foregroundColor(IslandTokens.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(vm.elapsed)
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundColor(IslandTokens.textSecondary)
                }
                .allowsHitTesting(false)
                HStack(spacing: 8) {
                    Button(action: { model.onMic?() }) {
                        HStack(spacing: 5) {
                            Image(systemName: vm.mic.symbol).font(.system(size: 12, weight: .semibold))
                            Text(vm.micLabel).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        }
                        .foregroundColor(micColor(vm.mic))
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Capsule().fill(vm.mic == .speaking ? IslandTokens.brand.opacity(0.22) : IslandTokens.surface))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!vm.micEnabled)
                    .help(vm.micHelp)
                    .accessibilityLabel(vm.micHelp)
                    Spacer(minLength: 4)
                    Button(action: { model.onLeave?() }) {
                        Text(vm.leaveLabel)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(IslandTokens.recording)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(Capsule().fill(IslandTokens.surface))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(vm.leaveHelp)
                    .accessibilityLabel(vm.leaveHelp)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private func micColor(_ mic: MeetingMiniMic) -> Color {
        switch mic {
        case .speaking, .open: return IslandTokens.brand
        case .muted: return IslandTokens.textSecondary
        case .locked, .requested: return IslandTokens.textTertiary
        }
    }
}
