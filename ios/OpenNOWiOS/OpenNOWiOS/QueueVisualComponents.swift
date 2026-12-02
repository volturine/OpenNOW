import SwiftUI

enum SessionSetupProgress {
    static let duration: TimeInterval = 12
    static let limit = 0.9

    static func fraction(elapsed: TimeInterval) -> Double {
        guard elapsed.isFinite else { return elapsed == .infinity ? limit : 0 }
        return min(limit, max(0, elapsed / duration * limit))
    }
}

// MARK: - Launch steps

/// Desktop's four launch steps (`LaunchStage.qml`), derived only from the session state (§6.7).
enum QueueLaunchStep: Int, CaseIterable, Comparable {
    case requested = 1
    case waitingForRig
    case settingUpRig
    case connecting

    /// The step in progress:
    /// - Session requested until a session exists.
    /// - Connecting the stream at status 3, until the streamer presents and this screen goes.
    /// - Setting up the rig at status 2, or at status 1 once the seat setup step says the rig is
    ///   being set up (`QueueSessionPhase.isSettingUp`: past the queue, step 3–5). Status 1 with
    ///   seat setup step 1 is still the queue, as everywhere else in the app.
    /// - Waiting for a rig otherwise.
    static func current(for session: ActiveSession?) -> QueueLaunchStep {
        guard let session else { return .requested }
        switch session.status {
        case 3: return .connecting
        case 2: return .settingUpRig
        default: return QueueSessionPhase.isSettingUp(session) ? .settingUpRig : .waitingForRig
        }
    }

    /// Desktop's wording, which turns into the outcome once the step is done.
    func label(isDone: Bool) -> String {
        switch self {
        case .requested: return "Session requested"
        case .waitingForRig: return isDone ? "Got a rig" : "Waiting for a rig"
        case .settingUpRig: return isDone ? "Rig is set up" : "Setting up the rig"
        case .connecting: return "Connecting the stream"
        }
    }

    static func < (lhs: QueueLaunchStep, rhs: QueueLaunchStep) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// The step rail: done steps get a mint check, the current one a `focus` spinner, the rest
/// their number.
struct QueueLaunchStepsView: View {
    let current: QueueLaunchStep

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(QueueLaunchStep.allCases, id: \.self) { step in
                QueueLaunchStepRow(step: step, current: current)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Session steps")
    }
}

private struct QueueLaunchStepRow: View {
    let step: QueueLaunchStep
    let current: QueueLaunchStep

    @Environment(\.openNowTheme) private var theme
    @ScaledMetric(relativeTo: .body) private var indicatorSize: CGFloat = 28

    private var isDone: Bool { step < current }
    private var isCurrent: Bool { step == current }

    var body: some View {
        HStack(spacing: 14) {
            indicator
                .frame(width: indicatorSize, height: indicatorSize)
            Text(step.label(isDone: isDone))
                .font(isCurrent ? OpenNOWFont.nunito(17, .black, relativeTo: .body) : Font.openNow.rowTitle)
                .foregroundStyle(isDone || isCurrent ? theme.label : theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 36)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(step.label(isDone: isDone))
        .accessibilityValue(isDone ? "Done" : isCurrent ? "In progress" : "")
    }

    @ViewBuilder private var indicator: some View {
        if isDone {
            Circle()
                .fill(theme.mint)
                .overlay(
                    OpenNOWIcon(.check, size: 14)
                        .foregroundStyle(OpenNOWThemeColor.contrastText(on: theme.dark.mint).color)
                )
        } else if isCurrent {
            QueueStepSpinner()
        } else {
            Circle()
                .strokeBorder(theme.seam, lineWidth: 2)
                .overlay(
                    Text(verbatim: "\(step.rawValue)")
                        .font(Font.openNow.small)
                        .foregroundStyle(theme.textMuted)
                )
        }
    }
}

/// The current step's arc, turning once every 1.2 s around a `focus` dot, as on desktop.
///
/// Built the way the queue's old indeterminate bar was, for the same reasons. The queue screen
/// observes the whole store and re-renders on every poll, so the angle comes from the clock rather
/// than from `@State` and an implicit `repeatForever` animation, which each re-render would
/// restart. `.transaction` stops the screen's own springs re-interpolating that angle. And the
/// rotation is a layer transform rather than a redraw, which matters on the one screen that may be
/// holding a WebRTC connection open. Parked under Reduce Motion, and paused off screen.
struct QueueStepSpinner: View {
    @Environment(\.openNowTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private let period: TimeInterval = 1.2

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(theme.focus.opacity(0.3), lineWidth: 2)
            TimelineView(.animation(paused: reduceMotion || scenePhase != .active)) { context in
                Circle()
                    .trim(from: 0, to: 0.32)
                    .stroke(theme.focus, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .padding(1.5)
                    .rotationEffect(.degrees(angle(at: context.date)))
            }
            .transaction { $0.animation = nil }
            Circle()
                .fill(theme.focus)
                .frame(width: 9, height: 9)
        }
        .accessibilityHidden(true)
    }

    private func angle(at date: Date) -> Double {
        guard !reduceMotion else { return -90 }
        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
        return phase * 360 - 90
    }
}

// MARK: - Your rig

/// One "Your rig" row. Only what the session reports, plus what was requested; desktop's rule is
/// that rows without data are hidden, never estimated.
struct QueueRigRow: Equatable, Identifiable {
    let label: String
    let value: String

    var id: String { label }

    /// GPU (only when the session reports one), Zone, and Requested (resolution · fps from the
    /// stream settings, worded as the details sheet's NEXT LAUNCH REQUESTS).
    static func rows(for session: ActiveSession?, settings: AppSettings, membershipTier: String?) -> [QueueRigRow] {
        guard let session else { return [] }
        var rows: [QueueRigRow] = []
        if let gpu = session.gpuType?.trimmingCharacters(in: .whitespacesAndNewlines), !gpu.isEmpty {
            rows.append(QueueRigRow(label: "GPU", value: gpu))
        }
        let zone = session.zone.trimmingCharacters(in: .whitespacesAndNewlines)
        if !zone.isEmpty {
            rows.append(QueueRigRow(label: "Zone", value: zone))
        }
        let requested = GameDetailsLaunchRequests(settings: settings, membershipTier: membershipTier, regions: [])
        rows.append(QueueRigRow(label: "Requested", value: requested.picture))
        return rows
    }
}

struct QueueRigPanel: View {
    let rows: [QueueRigRow]

    @Environment(\.openNowTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your rig")
                .openNowOverline()
                .foregroundStyle(theme.textMuted)
                .accessibilityAddTraits(.isHeader)
            ForEach(rows) { row in
                rowView(row)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.raised, in: RoundedRectangle(cornerRadius: OpenNOWRadius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OpenNOWRadius.panel, style: .continuous)
                .strokeBorder(theme.seamSoft, lineWidth: 1)
        )
    }

    @ViewBuilder private func rowView(_ row: QueueRigRow) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text(row.label)
                .font(Font.openNow.body)
                .foregroundStyle(theme.textMuted)
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            Text(verbatim: row.value)
                .font(OpenNOWFont.nunito(16, .black, relativeTo: .body))
                .foregroundStyle(theme.label)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .truncationMode(.head)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Waited

/// "WAITED 03:12", counted on this device from the session's start.
struct QueueWaitedText: View {
    let since: Date

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = Self.seconds(since: since, now: context.date)
            Text("Waited \(Self.clock(seconds))")
                .openNowOverline(12)
                .monospacedDigit()
                .foregroundStyle(theme.textMuted)
                .accessibilityLabel(
                    "Waited \(Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide)))"
                )
        }
    }

    static func seconds(since start: Date, now: Date) -> Int {
        max(0, Int(now.timeIntervalSince(start).rounded(.down)))
    }

    /// `mm:ss`, or `h:mm:ss` from an hour, as desktop's `LaunchStage.clock`.
    static func clock(_ seconds: Int) -> String {
        let seconds = max(0, seconds)
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        let rest = seconds % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%02d:%02d", minutes, rest)
    }
}

// MARK: - Status line

struct AndroidQueueStatusText: View {
    @Environment(\.openNowTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let text: String
    let position: Int?

    var body: some View {
        Group {
            if let position {
                HStack(spacing: 0) {
                    Text(prefix(for: position))
                    Text(String(position))
                        .foregroundStyle(urgencyColor(for: position))
                        .monospacedDigit()
                        .numericQueueTransition(value: position)
                        .shadow(
                            color: urgencyColor(for: position).opacity(position < 10 ? 0.55 : 0),
                            radius: position < 10 ? 14 : 0
                        )
                    Text(suffix(for: position))
                }
                .foregroundStyle(theme.label)
            } else {
                Text(text)
                    .foregroundStyle(text.localizedCaseInsensitiveCompare("Starting session") == .orderedSame
                        ? theme.focus : theme.label)
            }
        }
        .font(OpenNOWFont.nunito(19, .bold, relativeTo: .title3))
        .multilineTextAlignment(.leading)
        .lineLimit(2)
        .minimumScaleFactor(0.8)
        .transaction {
            if reduceMotion {
                $0.animation = nil
                $0.disablesAnimations = true
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }

    private func prefix(for position: Int) -> String {
        guard let range = text.range(of: String(position)) else { return "\(text) " }
        return String(text[..<range.lowerBound])
    }

    private func suffix(for position: Int) -> String {
        guard let range = text.range(of: String(position)) else { return "" }
        return String(text[range.upperBound...])
    }

    private func urgencyColor(for position: Int) -> Color {
        guard position < 10 else { return theme.label }
        let heat = Double(10 - max(1, position)) / 9
        return Color(
            red: 1,
            green: max(0.06, 0.57 - 0.49 * heat),
            blue: max(0.08, 0.25 - 0.17 * heat)
        )
    }
}
