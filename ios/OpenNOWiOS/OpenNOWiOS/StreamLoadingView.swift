import AVKit
import SwiftUI

/// The queue and loading screen (§6.7): the game's art behind a centred glass panel with the
/// STARTING overline, the title and queue position, the status line, desktop's four launch steps
/// (`LaunchStage.qml`), "Your rig", how long this device has waited, Minimize and Cancel. Cancel
/// always asks first, with desktop's queue copy. Always dark: it covers the app like the stream.
struct StreamLoadingView: View {
  @EnvironmentObject private var store: OpenNOWStore
  @Environment(\.openNowTheme) private var theme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  var coversBottomBar = false

  /// The window's safe area. The view lays itself out ignoring the safe area, as the tab
  /// surface's overlay already does, so the proxy reports none and UIKit supplies them.
  @State private var safeArea = EdgeInsets()
  @State private var cancelConfirmationVisible = false

  private var isPastQueue: Bool {
    store.activeSession.map(QueueSessionPhase.isPastQueue) ?? false
  }

  private var visibleQueuePosition: Int? {
    guard !isPastQueue, let position = store.displayQueuePosition, position > 0 else { return nil }
    return position
  }

  private var queueStatusText: String {
    if isPastQueue {
      // Past the queue the line names the launch step in progress, in its words, so the two
      // never disagree (status 2 is still setting up the rig; only status 3 connects).
      return QueueLaunchStep.current(for: store.activeSession).label(isDone: false)
    }
    if let position = visibleQueuePosition {
      return "Queue position \(position)"
    }
    if let adState = store.effectiveAdState {
      if adState.opportunity?.queuePaused == true || adState.isQueuePaused == true {
        return "Queue paused"
      }
    }
    if store.activeSession?.seatSetupStep == 1 {
      return "Waiting for a rig"
    }
    return store.isLaunchingSession ? "Starting session" : "Waiting in queue"
  }

  private var queueAdNotice: String? {
    guard !isPastQueue, let adState = store.effectiveAdState else { return nil }
    if adState.opportunity?.queuePaused == true || adState.isQueuePaused == true {
      return "Queue paused"
    }
    if store.activeQueueAd != nil, adState.sessionAdsRequired ?? adState.isAdsRequired {
      return "Watch ad to continue"
    }
    return nil
  }

  private var backgroundArt: URL? {
    guard let raw = store.activeSession?.game.queueArtworkUrl else { return nil }
    return URL(string: optimizedNvidiaArtworkURL(raw, targetPixelWidth: 1600))
  }

  private var rigRows: [QueueRigRow] {
    QueueRigRow.rows(
      for: store.activeSession,
      settings: store.currentStreamerSettings,
      membershipTier: store.subscription?.membershipTier ?? store.user?.membershipTier
    )
  }

  var body: some View {
    GeometryReader { proxy in
      let isWide = proxy.size.width >= 600 && proxy.size.width > proxy.size.height
        && !dynamicTypeSize.isAccessibilitySize
      ZStack {
        OpenNOWScreenBackground(style: .art, art: backgroundArt)

        ScrollView {
          Group {
            if let ad = store.activeQueueAd {
              queueAdPanel(ad: ad, isWide: isWide)
            } else {
              queueStatusPanel(isWide: isWide)
            }
          }
          .padding(.horizontal, OpenNOWSpacing.lg)
          .padding(.vertical, OpenNOWSpacing.xl)
          .padding(safeArea)
          .frame(maxWidth: .infinity)
          .frame(minHeight: proxy.size.height)
        }
        #if os(iOS)
          .scrollBounceBehavior(.basedOnSize)
        #endif
        .accessibilityHidden(cancelConfirmationVisible)

        if cancelConfirmationVisible {
          cancelConfirmation
            .transition(.opacity)
            .zIndex(1)
        }
      }
      .frame(width: proxy.size.width, height: proxy.size.height)
      .background(NativeStreamSafeAreaReader(insets: $safeArea).accessibilityHidden(true))
    }
    .ignoresSafeArea(edges: coversBottomBar ? .all : [.top, .leading, .trailing])
    .environment(\.colorScheme, .dark)
  }

  // MARK: Panels

  private func queueStatusPanel(isWide: Bool) -> some View {
    Group {
      if isWide {
        HStack(alignment: .top, spacing: OpenNOWSpacing.xxl) {
          VStack(alignment: .leading, spacing: 18) {
            header
            statusBlock
            QueueLaunchStepsView(current: QueueLaunchStep.current(for: store.activeSession))
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          VStack(alignment: .leading, spacing: 18) {
            rigAndWait
            footer
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        VStack(alignment: .leading, spacing: 18) {
          header
          statusBlock
          QueueLaunchStepsView(current: QueueLaunchStep.current(for: store.activeSession))
          rigAndWait
          footer
        }
      }
    }
    .padding(OpenNOWSpacing.xl)
    .openNowGlass(radius: OpenNOWRadius.glass, strong: true)
    .frame(maxWidth: isWide ? 820 : 540)
    .animation(reduceMotion ? nil : OpenNOWMotion.standard, value: isPastQueue)
  }

  private func queueAdPanel(ad: SessionAdInfo, isWide: Bool) -> some View {
    Group {
      if isWide {
        HStack(alignment: .center, spacing: OpenNOWSpacing.xl) {
          QueueAdPlayerCard(ad: ad, compact: true)
            .environmentObject(store)
          VStack(alignment: .leading, spacing: 14) {
            header
            statusBlock
            footer
          }
          .frame(maxWidth: 300, alignment: .leading)
        }
      } else {
        VStack(alignment: .leading, spacing: 14) {
          header
          QueueAdPlayerCard(ad: ad)
            .environmentObject(store)
          statusBlock
          footer
        }
      }
    }
    .padding(OpenNOWSpacing.xl)
    .openNowGlass(radius: OpenNOWRadius.glass, strong: true)
    .frame(maxWidth: isWide ? 900 : 620)
  }

  // MARK: Pieces

  /// Art, the STARTING overline with the position chip, and the title.
  private var header: some View {
    VStack(alignment: .leading, spacing: 10) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) {
          startingOverline
          Spacer(minLength: 8)
          positionChip
        }
        VStack(alignment: .leading, spacing: 8) {
          startingOverline
          positionChip
        }
      }

      HStack(spacing: 14) {
        if let game = store.activeSession?.game {
          GameArtworkView(game: game, iconSize: 22, role: .queue)
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: OpenNOWRadius.tile, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: OpenNOWRadius.tile, style: .continuous)
                .strokeBorder(theme.seam, lineWidth: 1)
            )
            .accessibilityHidden(true)
        } else {
          BrandLogoView(size: 36)
            .frame(width: 52, height: 52)
            .background(theme.raised, in: RoundedRectangle(cornerRadius: OpenNOWRadius.tile, style: .continuous))
            .accessibilityHidden(true)
        }

        Text(store.activeSession?.game.title ?? "Starting stream")
          .font(Font.openNow.sheetTitle)
          .tracking(OpenNOWTracking.sheetTitle)
          .foregroundStyle(theme.label)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isHeader)
      }
    }
  }

  private var startingOverline: some View {
    Text("STARTING")
      .openNowOverline()
      .foregroundStyle(theme.focus)
  }

  @ViewBuilder private var positionChip: some View {
    if let position = visibleQueuePosition {
      QueuePositionChip(position: position)
    }
  }

  /// The status line, the queue trend and any ad notice.
  private var statusBlock: some View {
    VStack(alignment: .leading, spacing: 8) {
      AndroidQueueStatusText(text: queueStatusText, position: visibleQueuePosition)
      if visibleQueuePosition != nil {
        QueueTrendStrip(trend: store.queueTrend)
      }
      if let message = queueAdNotice {
        Label(message, systemImage: "info.circle")
          .font(Font.openNow.caption)
          .foregroundStyle(theme.warningText)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  @ViewBuilder private var rigAndWait: some View {
    let rows = rigRows
    if !rows.isEmpty {
      QueueRigPanel(rows: rows)
    }
    if let startedAt = store.activeSession?.startedAt {
      QueueWaitedText(since: startedAt)
    }
  }

  private var footer: some View {
    VStack(alignment: .leading, spacing: 12) {
      actionButtons
      queueError
    }
  }

  private var actionButtons: some View {
    let layout = dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(spacing: OpenNOWSpacing.sm))
      : AnyLayout(HStackLayout(spacing: OpenNOWSpacing.sm))
    return layout {
      Button {
        Haptics.light()
        store.minimizeQueueOverlay()
      } label: {
        Text("Minimize")
          .frame(maxWidth: .infinity)
      }
      .accessibilityHint("Keep waiting while browsing OpenNOW")

      Button(role: .destructive) {
        Haptics.light()
        presentCancelConfirmation()
      } label: {
        Text("Cancel")
          .frame(maxWidth: .infinity)
      }
      .accessibilityHint("Asks before ending the session")
    }
    .buttonStyle(QueueActionButtonStyle())
  }

  @ViewBuilder private var queueError: some View {
    if let error = store.sessionError, !error.isEmpty {
      Text(error)
        .font(Font.openNow.caption)
        .foregroundStyle(theme.dangerText)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  // MARK: Cancel confirmation

  private func presentCancelConfirmation() {
    withAnimation(OpenNOWMotionToken.sheetIn.animation(reduceMotion: reduceMotion)) {
      cancelConfirmationVisible = true
    }
  }

  private func keepWaiting() {
    withAnimation(OpenNOWMotionToken.sheetOut.animation(reduceMotion: reduceMotion)) {
      cancelConfirmationVisible = false
    }
  }

  private func confirmCancel() {
    Haptics.medium()
    cancelConfirmationVisible = false
    Task { await store.endSession() }
  }

  /// Desktop's `DesktopStreamExitConfirm` with its queue copy (§8).
  private var cancelConfirmation: some View {
    ZStack {
      theme.modalScrim
        .contentShape(Rectangle())
        .onTapGesture { keepWaiting() }
        .ignoresSafeArea()
        .accessibilityHidden(true)

      ViewThatFits(in: .vertical) {
        cancelConfirmationCard
        ScrollView {
          cancelConfirmationCard
            .padding(.vertical, 12)
        }
      }
      .padding(.horizontal, 24)
      .padding(.vertical, 12)
      .padding(safeArea)
    }
    .onAppear { UIAccessibility.post(notification: .screenChanged, argument: nil) }
  }

  private var cancelConfirmationCard: some View {
    OpenNOWConfirmCard(
      eyebrow: "END SESSION",
      title: "End this cloud session?",
      message: "Your session request will be cancelled and you will leave the queue."
    ) {
      Button { keepWaiting() } label: { OpenNOWConfirmButtonLabel("Keep waiting") }
        .buttonStyle(.openNowPrimary)
    } confirm: {
      Button(role: .destructive) { confirmCancel() } label: { OpenNOWConfirmButtonLabel("End session") }
        .buttonStyle(.openNowDanger)
    }
    .accessibilityAction(.escape) { keepWaiting() }
  }
}

/// Minimize and Cancel: a capsule as tall as a touch target needs and no wider than its title.
/// Cancel (`.destructive`) takes the danger colours.
struct QueueActionButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    QueueActionButtonBody(configuration: configuration)
  }
}

private struct QueueActionButtonBody: View {
  let configuration: ButtonStyleConfiguration
  @Environment(\.openNowTheme) private var theme

  private var isDestructive: Bool { configuration.role == .destructive }

  var body: some View {
    let pressed = configuration.isPressed
    configuration.label
      .font(Font.openNow.button)
      .foregroundStyle(isDestructive ? theme.dangerText : theme.label)
      .multilineTextAlignment(.center)
      .padding(.horizontal, 18)
      .padding(.vertical, 8)
      .frame(minWidth: OpenNOWSpacing.hitTarget, minHeight: OpenNOWSpacing.hitTarget)
      .background(
        isDestructive ? theme.coral.opacity(pressed ? 0.16 : 0.08) : pressed ? theme.raisedStrong : theme.raised,
        in: Capsule()
      )
      .overlay(Capsule().strokeBorder(isDestructive ? theme.coral.opacity(0.32) : theme.raisedStrong, lineWidth: 1))
      .contentShape(Capsule())
      .openNowInteractive(Capsule(), isPressed: pressed)
  }
}

/// "#12 in queue", in the tone of desktop's launch status chip.
private struct QueuePositionChip: View {
  let position: Int
  @Environment(\.openNowTheme) private var theme

  var body: some View {
    HStack(spacing: 7) {
      Circle()
        .fill(theme.focus)
        .frame(width: 7, height: 7)
      Text("#\(position) in queue")
        .font(Font.openNow.monoSubtitle)
        .textCase(.uppercase)
        .tracking(OpenNOWTracking.monoSubtitle)
        .lineLimit(1)
        .monospacedDigit()
    }
    .foregroundStyle(theme.focus)
    .padding(.horizontal, 12)
    .frame(minHeight: 28)
    .background(theme.focus.opacity(0.12), in: Capsule())
    .overlay(Capsule().strokeBorder(theme.focus.opacity(0.5), lineWidth: 1))
    .fixedSize()
    .openNowChromeText()
    // The status line beside it already reads "Queue position N".
    .accessibilityHidden(true)
  }
}

private struct QueueTrendStrip: View {
  let trend: QueueTrendEstimator

  @Environment(\.openNowTheme) private var theme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { context in
      let supportLine = trend.supportLine(now: context.date)
      if let supportLine {
        Text(supportLine)
          .font(Font.openNow.caption)
          .foregroundStyle(tint(now: context.date))
          .monospacedDigit()
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("Queue trend")
          .accessibilityValue(supportLine)
          .accessibilityHint("Wait estimates are based on observed queue movement")
          .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
          .animation(reduceMotion ? nil : OpenNOWMotion.fast, value: supportLine)
      }
    }
  }

  private func tint(now: Date) -> Color {
    switch trend.trend(now: now) {
    case .moving: return theme.focus
    case .holding: return theme.warningText
    case .slipped: return theme.dangerText
    case .unknown: return theme.textMuted
    }
  }
}

// Bare AVPlayerViewController wrapper — no system transport controls so only
// our custom play/pause button is visible (no ±10s skip buttons).
private struct AdVideoView: UIViewControllerRepresentable {
  let player: AVPlayer

  func makeUIViewController(context: Context) -> AVPlayerViewController {
    let vc = AVPlayerViewController()
    vc.player = player
    vc.showsPlaybackControls = false
    vc.videoGravity = .resizeAspect
    return vc
  }

  func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
    vc.player = player
  }
}

private struct QueueAdPlayerCard: View {
  @EnvironmentObject private var store: OpenNOWStore
  @Environment(\.openURL) private var openURL
  @Environment(\.openNowTheme) private var theme
  let ad: SessionAdInfo
  var compact = false

  @State private var player = AVPlayer()
  @State private var adDurationObserver: Any?
  @State private var adEndObserver: NSObjectProtocol?
  @State private var currentItemId: String?
  @State private var watchedTimeMs = 0
  @State private var didSendFinish = false
  @State private var hasReportedPlaying = false
  @State private var isPaused = false
  @State private var isMuted = false
  @State private var isPlaying = false
  @State private var isShowingReportConfirmation = false

  var body: some View {
    if !didSendFinish {
      VStack(alignment: .leading, spacing: compact ? 7 : 10) {
        HStack(spacing: 8) {
          Image(systemName: "play.rectangle.fill")
            .foregroundStyle(theme.warningText)
            .accessibilityHidden(true)
          Text("Advertisement")
            .openNowOverline()
            .foregroundStyle(theme.textMuted)

          Spacer(minLength: 8)

          Button {
            isShowingReportConfirmation = true
          } label: {
            Label("Report Ad", systemImage: "exclamationmark.bubble")
              .font(Font.openNow.small)
              .lineLimit(1)
              .minimumHitTarget()
          }
          .buttonStyle(.plain)
          .foregroundStyle(theme.textMuted)
          .accessibilityHint("Opens NVIDIA Support after confirmation")
        }

        Group {
          if let mediaUrl = preferredMediaURLString(for: ad), let url = URL(string: mediaUrl) {
            ZStack(alignment: .bottom) {
              AdVideoView(player: player)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: OpenNOWRadius.tile, style: .continuous))

              HStack {
                Button {
                  if isPlaying {
                    player.pause()
                  } else {
                    player.play()
                  }
                } label: {
                  Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(theme.mediaForeground)
                    .frame(width: OpenNOWSpacing.hitTarget, height: OpenNOWSpacing.hitTarget)
                    .background(theme.shell.opacity(0.72), in: Circle())
                    .overlay(Circle().strokeBorder(theme.seam, lineWidth: 1))
                }
                .accessibilityLabel(isPlaying ? "Pause ad" : "Play ad")

                Spacer()

                Button {
                  toggleMute()
                } label: {
                  Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(theme.mediaForeground)
                    .frame(width: OpenNOWSpacing.hitTarget, height: OpenNOWSpacing.hitTarget)
                    .background(theme.shell.opacity(0.72), in: Circle())
                    .overlay(Circle().strokeBorder(theme.seam, lineWidth: 1))
                }
                .accessibilityLabel(isMuted ? "Unmute ad" : "Mute ad")
              }
              .padding(8)
            }
            .onAppear {
              configurePlayer(url: url)
            }
            .onChangeCompat(of: ad.adId) { _ in
              didSendFinish = false
              hasReportedPlaying = false
              isPaused = false
              isPlaying = false
              configurePlayer(url: url)
            }
            .onDisappear {
              teardownPlayer()
            }
          } else {
            RoundedRectangle(cornerRadius: OpenNOWRadius.tile, style: .continuous)
              .fill(theme.raised)
              .frame(height: 150)
              .overlay(
                VStack(spacing: 6) {
                  Image(systemName: "video.slash.fill")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(theme.textMuted)
                    .accessibilityHidden(true)
                  Text("Ad media unavailable")
                    .font(Font.openNow.caption)
                    .foregroundStyle(theme.textMuted)
                }
              )
          }
        }

        if let message = store.effectiveAdState?.message, !message.isEmpty {
          Text(message)
            .font(compact ? Font.openNow.small : Font.openNow.caption)
            .foregroundStyle(theme.textMuted)
            .lineLimit(compact ? 2 : nil)
            .minimumScaleFactor(0.82)
        }
      }
      .padding(compact ? 9 : 12)
      .background(
        RoundedRectangle(cornerRadius: OpenNOWRadius.panel, style: .continuous)
          .fill(theme.raised)
          .overlay(
            RoundedRectangle(cornerRadius: OpenNOWRadius.panel, style: .continuous)
              .strokeBorder(theme.warningText.opacity(0.28), lineWidth: 1)
          )
      )
      .frame(maxWidth: .infinity)
      .confirmationDialog(
        "Report this ad?",
        isPresented: $isShowingReportConfirmation,
        titleVisibility: .visible
      ) {
        Button("Open NVIDIA Support") {
          if let supportURL = URL(string: "https://www.nvidia.com/en-us/support/consumer/") {
            openURL(supportURL)
          }
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text(
          "Open NVIDIA Support to report this queue ad. OpenNOW does not automatically send the ad or your account details."
        )
      }
    }
  }

  private func preferredMediaURLString(for ad: SessionAdInfo) -> String? {
    if let firstMedia = ad.adMediaFiles.first(where: { ($0.mediaFileUrl ?? "").isEmpty == false })?
      .mediaFileUrl
    {
      return firstMedia
    }
    if let adUrl = ad.adUrl, !adUrl.isEmpty {
      return adUrl
    }
    if let mediaUrl = ad.mediaUrl, !mediaUrl.isEmpty {
      return mediaUrl
    }
    return nil
  }

  private func configurePlayer(url: URL) {
    guard currentItemId != ad.adId else { return }
    teardownPlayer()
    currentItemId = ad.adId
    watchedTimeMs = 0
    didSendFinish = false
    hasReportedPlaying = false
    isPaused = false
    isPlaying = false

    let item = AVPlayerItem(url: url)
    player.replaceCurrentItem(with: item)
    player.isMuted = isMuted
    player.volume = 0.3
    player.play()

    adDurationObserver = player.addPeriodicTimeObserver(
      forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
      queue: .main
    ) { _ in
      watchedTimeMs = max(0, Int((player.currentTime().seconds * 1000).rounded()))
      let nowPlaying = player.rate > 0.01
      isPlaying = nowPlaying
      if nowPlaying, !hasReportedPlaying {
        hasReportedPlaying = true
        isPaused = false
        Task { @MainActor in
          store.reportQueueAdStarted(adId: ad.adId)
        }
      } else if !nowPlaying, hasReportedPlaying, !didSendFinish, !isPaused {
        isPaused = true
        Task { @MainActor in
          store.reportQueueAdPaused(adId: ad.adId)
        }
      } else if nowPlaying {
        isPaused = false
      }
    }

    adEndObserver = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime,
      object: item,
      queue: .main
    ) { _ in
      guard !didSendFinish else { return }
      didSendFinish = true
      isPlaying = false
      Task { @MainActor in
        store.reportQueueAdFinished(adId: ad.adId, watchedTimeInMs: watchedTimeMs)
      }
    }
  }

  private func teardownPlayer() {
    player.pause()
    if let observer = adDurationObserver {
      player.removeTimeObserver(observer)
      adDurationObserver = nil
    }
    if let observer = adEndObserver {
      NotificationCenter.default.removeObserver(observer)
      adEndObserver = nil
    }
  }

  private func toggleMute() {
    isMuted.toggle()
    player.isMuted = isMuted
  }

}
