import LunaCommunityMacCore
import SwiftUI

struct LunaCommunityRootView: View {
    @ObservedObject var workspace: MacWorkspace

    private let brandAccent = Color(red: 0.18, green: 0.56, blue: 0.42)

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            if workspace.phase == .disconnected || workspace.phase == .connecting {
                connectView
            } else {
                sessionView
            }
        }
        .frame(minWidth: 560, minHeight: 620)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("Luna Translator")
                        .font(.system(size: 16, weight: .bold))
                    Text("macOS Community")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(brandAccent.opacity(0.14), in: Capsule())
                        .foregroundStyle(brandAccent)
                }
                Text("Self-hosted real-time simultaneous interpretation")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if workspace.phase != .disconnected && workspace.phase != .connecting {
                Button {
                    workspace.toggleFloatingSubtitles()
                } label: {
                    Label(
                        workspace.floatingSubtitlesEnabled ? "Hide Subtitles" : "Floating Subtitles",
                        systemImage: workspace.floatingSubtitlesEnabled ? "captions.bubble.fill" : "captions.bubble"
                    )
                }
                .controlSize(.small)

                Button {
                    workspace.toggleMute()
                } label: {
                    Image(systemName: workspace.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                }
                .help(workspace.muted ? "Unmute translated audio (⌘M)" : "Mute translated audio (⌘M)")
                .controlSize(.small)

                Button("Disconnect") {
                    workspace.disconnect()
                }
                .disabled(workspace.busy)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var connectView: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer(minLength: 10)
            VStack(alignment: .leading, spacing: 6) {
                Text("Connect to Your Self-Hosted Workspace")
                    .font(.title3.weight(.semibold))
                Text("Start the Go backend with ./start.sh or Docker Compose, then connect over http://localhost:8088 or your HTTPS workspace URL.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Workspace URL")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("http://localhost:8088", text: $workspace.address)
                        .textFieldStyle(.roundedBorder)
                        .disabled(workspace.phase == .connecting)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Workspace Password")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    SecureField("ADMIN_PASSWORD", text: $workspace.password)
                        .textFieldStyle(.roundedBorder)
                        .disabled(workspace.phase == .connecting)
                        .onSubmit { workspace.connect() }
                }
            }
            .padding(16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))

            if let error = workspace.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            HStack {
                Button {
                    workspace.connect()
                } label: {
                    if workspace.phase == .connecting {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Connect Workspace")
                            .frame(minWidth: 140)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(brandAccent)
                .disabled(workspace.phase == .connecting || workspace.address.trimmingCharacters(in: .whitespaces).isEmpty)

                if workspace.phase == .connecting {
                    Button("Cancel") { workspace.cancel() }
                }
                Spacer()
            }

            Spacer()
        }
        .padding(24)
    }

    private var sessionView: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let config = workspace.config {
                controlsCard(config: config)
            }

            if let error = workspace.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            transcriptCard
            actionFooter
        }
        .padding(18)
    }

    private func controlsCard(config: MacWorkspaceConfig) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Picker("Provider", selection: $workspace.provider) {
                    ForEach(config.readyProviders) { p in
                        Text(p.label).tag(p.id)
                    }
                }
                .disabled(workspace.busy)

                Picker("Audio Input", selection: $workspace.audioSource) {
                    ForEach(MacAudioSource.allCases) { mode in
                        Text(mode.shortTitle).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 230)
                .disabled(workspace.busy)
            }

            HStack(spacing: 12) {
                Picker("Source", selection: Binding(
                    get: { workspace.source },
                    set: { workspace.setSource($0) }
                )) {
                    ForEach(config.consumerSourceLanguages, id: \.self) { code in
                        Text(MacLanguage(id: code).label).tag(code)
                    }
                }
                .disabled(workspace.busy)

                Image(systemName: "arrow.right")
                    .foregroundStyle(.secondary)

                Picker("Target", selection: $workspace.target) {
                    ForEach(config.consumerTargetLanguages.filter { $0 != workspace.source }, id: \.self) { code in
                        Text(MacLanguage(id: code).label).tag(code)
                    }
                }
                .disabled(workspace.busy)

                Picker("Overlay", selection: $workspace.subtitleDisplay) {
                    ForEach(MacSubtitleDisplay.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .frame(maxWidth: 185)
            }

            if workspace.audioSource == .systemAudio && !MacAudioEngine.hasScreenCapturePermission() {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.badge.exclamationmark")
                        .foregroundStyle(.orange)
                    Text("System Audio uses ScreenCaptureKit and requires Screen & System Audio Recording permission.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Grant Permission") {
                        workspace.openScreenRecordingSettings()
                    }
                    .controlSize(.mini)
                }
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
    }

    private var transcriptCard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("ORIGINAL")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(workspace.original.isEmpty ? "Start live interpreting or run the simulation sample." : workspace.original)
                        .font(.body)
                        .foregroundStyle(workspace.original.isEmpty ? .secondary : .primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("TRANSLATION")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(brandAccent)
                        Spacer()
                        if workspace.receivedAudioChunks > 0 {
                            Label("Audio \(workspace.muted ? "(muted)" : "playing")", systemImage: workspace.muted ? "speaker.slash" : "waveform")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(workspace.translation.isEmpty ? "Translated captions and speech will appear here." : workspace.translation)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(workspace.translation.isEmpty ? .secondary : brandAccent)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
        )
    }

    private var actionFooter: some View {
        HStack(spacing: 12) {
            if workspace.busy {
                Button(role: .destructive) {
                    if workspace.phase == .streaming && !workspace.runningSample {
                        workspace.stop()
                    } else {
                        workspace.cancel()
                    }
                } label: {
                    Label(
                        workspace.phase == .finishing ? "Finishing…" : "Stop Interpreting",
                        systemImage: "stop.circle.fill"
                    )
                    .frame(minWidth: 150)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(workspace.phase == .finishing)
                .keyboardShortcut(.escape, modifiers: [])
            } else {
                Button {
                    workspace.start(sample: false)
                } label: {
                    Label(
                        workspace.audioSource == .systemAudio ? "Capture System Audio" : "Start Microphone",
                        systemImage: workspace.audioSource == .systemAudio ? "speaker.wave.3.fill" : "mic.fill"
                    )
                    .frame(minWidth: 160)
                }
                .buttonStyle(.borderedProminent)
                .tint(brandAccent)
                .disabled(!workspace.canStart)

                if workspace.provider == "demo" {
                    Button {
                        workspace.start(sample: true)
                    } label: {
                        Label("Run Simulation Sample", systemImage: "play.circle")
                    }
                    .disabled(!workspace.canStart)
                }
            }

            Spacer()

            Text(statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var statusText: String {
        switch workspace.phase {
        case .disconnected: "Disconnected"
        case .connecting: "Connecting…"
        case .ready: workspace.finished ? "Session completed" : "Ready"
        case .starting: "Starting session…"
        case .streaming: workspace.runningSample ? "Running simulation…" : "Live (\(workspace.audioSource.shortTitle))"
        case .finishing: "Flushing final captions & audio…"
        }
    }
}
