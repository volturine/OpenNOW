import SwiftUI

// MARK: - Session status summary

/// What every surface says about the running cloud session (§4.3): the pill's Home dot, the
/// header chip, the iPad sidebar card and, from step 1d, the Home strip. Built only from state
/// the store already has (`activeSession.status`, `queuePosition`, `sessionAvailability` and the
/// remote jump-back candidate); this is the logic the old top banner carried.
struct SessionStatusSummary: Equatable {
    enum Phase: Equatable {
        /// Status 1. `position` is nil while the server has not reported one.
        case queued(position: Int?)
        /// Status 2.
        case readyToConnect
        /// Status 3. `elsewhere` when this platform cannot embed the stream.
        case readyToReturn(elsewhere: Bool)
        case checking
        case unverified
        /// A session found on the account that this device has not attached to yet.
        case remote
    }

    enum Tone: Equatable {
        case waiting
        case ready
        case checking
        case unknown
    }

    let title: String
    let phase: Phase
    var game: CloudGame?

    init(title: String, phase: Phase, game: CloudGame? = nil) {
        self.title = title
        self.phase = phase
        self.game = game
    }

    /// The same decision the old banner made, without the store, so it can be tested directly.
    init?(
        title: String,
        activeStatus: Int?,
        queuePosition: Int?,
        availability: SessionAvailability,
        hasRemoteCandidate: Bool,
        supportsEmbeddedStreamer: Bool,
        game: CloudGame? = nil
    ) {
        guard let status = activeStatus else {
            guard hasRemoteCandidate else { return nil }
            self.init(title: title, phase: .remote, game: game)
            return
        }
        let phase: Phase
        switch availability {
        case .checking: phase = .checking
        case .unverified: phase = .unverified
        case .available:
            switch status {
            case 3: phase = .readyToReturn(elsewhere: !supportsEmbeddedStreamer)
            case 2: phase = .readyToConnect
            default: phase = .queued(position: queuePosition)
            }
        }
        self.init(title: title, phase: phase, game: game)
    }

    @MainActor
    init?(store: OpenNOWStore) {
        if let active = store.activeSession {
            self.init(title: active.game.title, activeStatus: active.status, queuePosition: active.queuePosition,
                      availability: store.sessionAvailability, hasRemoteCandidate: false,
                      supportsEmbeddedStreamer: store.supportsEmbeddedStreamer, game: active.game)
            return
        }
        guard let candidate = store.primaryRemoteJumpBackSession else { return nil }
        let game = store.gameForRemoteSession(candidate)
        self.init(title: game?.title ?? "Cloud session", activeStatus: nil, queuePosition: nil,
                  availability: store.sessionAvailability, hasRemoteCandidate: true,
                  supportsEmbeddedStreamer: store.supportsEmbeddedStreamer, game: game)
    }

    var tone: Tone {
        switch phase {
        case .queued: return .waiting
        case .readyToConnect, .readyToReturn: return .ready
        case .checking: return .checking
        case .unverified, .remote: return .unknown
        }
    }

    /// The chip's label (§4.3 "Short label").
    var shortLabel: String {
        switch phase {
        case .queued(let position?): return position == 1 ? "Next" : "Queue #\(position)"
        case .queued(nil): return "Queued"
        case .readyToConnect, .readyToReturn: return "Ready"
        case .checking: return "Checking"
        case .unverified, .remote: return "Check"
        }
    }

    /// The strip's and sidebar card's subtitle (§4.3 "Long subtitle").
    var longSubtitle: String {
        switch phase {
        case .queued(let position?): return position == 1 ? "Next in queue" : "Queue #\(position)"
        case .queued(nil): return "Queued"
        case .readyToConnect: return "Ready to connect"
        case .readyToReturn(let elsewhere): return elsewhere ? "Ready on another platform" : "Ready to return"
        case .checking: return "Checking cloud session…"
        case .unverified: return "Status unavailable · Tap to check"
        case .remote: return "Check cloud session"
        }
    }

    /// Spoken after the tab name on the pill's Home item and the sidebar's Home row.
    var homeAccessibilityValue: String {
        switch phase {
        case .queued(let position?): return position == 1 ? "next in queue" : "queue position \(position)"
        case .queued(nil): return "session queued"
        case .readyToConnect, .readyToReturn: return "session ready"
        case .checking: return "checking session"
        case .unverified, .remote: return "session status unavailable"
        }
    }

    var isChecking: Bool { phase == .checking }
}

// MARK: - Status dot

/// The 8 pt status dot: `ledAmber` while queued, `mint` when ready, `textMuted` when unknown.
/// Checking shows a small spinner where there is room for one.
struct OpenNOWSessionStatusDot: View {
    let tone: SessionStatusSummary.Tone
    var size: CGFloat = 8
    var spinsWhileChecking = true

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        if tone == .checking && spinsWhileChecking {
            ProgressView()
                .controlSize(.mini)
                .frame(width: max(size, 12), height: max(size, 12))
        } else {
            Circle()
                .fill(color)
                .frame(width: size, height: size)
        }
    }

    private var color: Color {
        switch tone {
        case .waiting: return theme.ledAmber
        case .ready: return theme.mint
        case .checking, .unknown: return theme.textMuted
        }
    }
}

// MARK: - Session chip

/// Header chip for the running session (§2, §4.3): 44 pt capsule, `glassStrong` with a seam, the
/// status dot and a Plex Bold 12 short status. Tapping it returns to the session; the context
/// menu offers ending it through the existing confirmation. Draws nothing without a session.
struct OpenNOWSessionChip: View {
    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.openNowTheme) private var theme
    @State private var pendingEnd: SessionEndTarget?

    var body: some View {
        if let summary = SessionStatusSummary(store: store) {
            Button {
                Haptics.light()
                store.jumpBackToSession()
            } label: {
                HStack(spacing: 7) {
                    OpenNOWSessionStatusDot(tone: summary.tone)
                    Text(summary.shortLabel)
                        .font(OpenNOWFont.mono(12, relativeTo: .caption))
                        .tracking(0.4)
                        .foregroundStyle(theme.label)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 36)
                .background(theme.glassStrong, in: Capsule())
                .overlay(Capsule().strokeBorder(theme.seam, lineWidth: 1))
                .frame(minHeight: OpenNOWSpacing.hitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(OpenNOWPressScaleStyle())
            .disabled(store.isLaunchingSession || store.isEndingSession || summary.isChecking)
            .openNowChromeText()
            .accessibilityLabel("Session, \(summary.longSubtitle)")
            .accessibilityHint("Returns to \(summary.title)")
            .contextMenu {
                if let session = store.activeSession {
                    Button(role: .destructive) {
                        pendingEnd = .current(session)
                    } label: {
                        Label("End Session…", systemImage: "stop.circle")
                    }
                }
            }
            .openNowSessionEndConfirmation($pendingEnd)
        }
    }
}

/// Only the 0.985 press scale and the focus ring; the label draws its own surface.
struct OpenNOWPressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressBody(configuration: configuration)
    }

    private struct PressBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .openNowInteractive(Capsule(), isPressed: configuration.isPressed, showsHover: false)
                .opacity(isEnabled ? 1 : 0.45)
        }
    }
}

// MARK: - End-session confirmation

private struct OpenNOWSessionEndConfirmation: ViewModifier {
    @EnvironmentObject private var store: OpenNOWStore
    @Binding var pendingEnd: SessionEndTarget?

    func body(content: Content) -> some View {
        content.confirmationDialog(
            pendingEnd?.title ?? "End Cloud Session?",
            isPresented: Binding(get: { pendingEnd != nil }, set: { if !$0 { pendingEnd = nil } }),
            titleVisibility: .visible,
            presenting: pendingEnd
        ) { target in
            Button(target.actionTitle, role: .destructive) {
                // The session may have moved on while the dialog was up; only end the one shown.
                guard target.matches(activeSession: store.activeSession, remoteSessions: store.resumableSessions) else {
                    pendingEnd = nil
                    return
                }
                pendingEnd = nil
                Haptics.medium()
                Task { await store.endSession() }
            }
            Button("Keep Session", role: .cancel) { pendingEnd = nil }
        } message: { target in
            Text(target.message)
        }
    }
}

extension View {
    /// The existing "End Cloud Session?" / "Leave Queue?" confirmation (`SessionEndTarget`).
    func openNowSessionEndConfirmation(_ pendingEnd: Binding<SessionEndTarget?>) -> some View {
        modifier(OpenNOWSessionEndConfirmation(pendingEnd: pendingEnd))
    }
}
