import SwiftUI

// MARK: - Fields

/// One stream setting a game can have its own value for. Aspect ratio and resolution are listed
/// apart but saved together (`GameStreamOverride`): choosing either sets both, and Default on
/// either clears both. The touch sheet and console Details both offer these, from `choices`.
enum GameStreamSettingsField: String, CaseIterable, Identifiable {
    case aspectRatio
    case resolution
    case frameRate
    case maxBitrate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .aspectRatio: return String(localized: "Aspect Ratio")
        case .resolution: return String(localized: "Resolution")
        case .frameRate: return String(localized: "Frame Rate")
        case .maxBitrate: return String(localized: "Max Bitrate")
        }
    }

    /// Whether the game has its own value for this field.
    func isSet(in override: GameStreamOverride?) -> Bool {
        guard let override else { return false }
        switch self {
        case .aspectRatio, .resolution: return override.aspectRatio != nil && override.resolution != nil
        case .frameRate: return override.fps != nil
        case .maxBitrate: return override.maxBitrateMbps != nil
        }
    }

    /// The field's value in `settings`, as the choices name it.
    func valueLabel(_ settings: AppSettings) -> String {
        switch self {
        case .aspectRatio: return settings.preferredAspectRatio
        case .resolution: return Self.resolutionLabel(settings.preferredResolution, aspectRatio: settings.preferredAspectRatio)
        case .frameRate: return Self.frameRateLabel(settings.preferredFPS)
        case .maxBitrate: return SettingsStreamQualityOptions.bitrateLabel(settings.maxBitrateMbps)
        }
    }

    /// The global value first (Default), then what Settings offers for the field on
    /// `membershipTier`; each choice carries the override it would save. A saved value the plan
    /// no longer offers stays listed, unavailable, so the list never hides what is saved.
    func choices(override: GameStreamOverride?, global: AppSettings,
                 membershipTier: String?) -> [GameStreamSettingsChoice] {
        let current = override ?? GameStreamOverride()
        let isSet = isSet(in: override)
        let defaultChoice = GameStreamSettingsChoice(id: "default", label: valueLabel(global), isDefault: true,
                                                     isEnabled: true, isCurrent: !isSet,
                                                     result: clearing(current))
        var values: [(id: String, label: String, isEnabled: Bool, isCurrent: Bool, result: GameStreamOverride)] = []
        switch self {
        case .aspectRatio:
            values = SettingsStreamQualityOptions.aspectRatios.map { aspect in
                (aspect, aspect, true, isSet && current.aspectRatio == aspect,
                 current.choosingAspectRatio(aspect, global: global))
            }
        case .resolution:
            let aspect = current.aspectRatio ?? global.preferredAspectRatio
            values = SettingsStreamQualityOptions.resolutionOptions(aspectRatio: aspect, membershipTier: membershipTier)
                .map { option in
                    (option.value, option.label, option.isEnabled, isSet && current.resolution == option.value,
                     current.choosingResolution(option.value, global: global))
                }
            if isSet, let saved = current.resolution, !values.contains(where: { $0.id == saved }) {
                values.append((saved, Self.resolutionLabel(saved, aspectRatio: aspect), false, true, current))
            }
        case .frameRate:
            values = SettingsStreamQualityOptions.frameRates(membershipTier: membershipTier).map { fps in
                var result = current
                result.fps = fps
                return ("\(fps)", Self.frameRateLabel(fps), true, current.fps == fps, result)
            }
            if let saved = current.fps, !values.contains(where: { $0.id == "\(saved)" }) {
                values.append(("\(saved)", Self.frameRateLabel(saved), false, true, current))
            }
        case .maxBitrate:
            values = SettingsStreamQualityOptions.bitrates.map { bitrate in
                var result = current
                result.maxBitrateMbps = bitrate
                return ("\(bitrate)", SettingsStreamQualityOptions.bitrateLabel(bitrate), true,
                        current.maxBitrateMbps == bitrate, result)
            }
        }
        return [defaultChoice] + values.map {
            GameStreamSettingsChoice(id: $0.id, label: $0.label, isDefault: false, isEnabled: $0.isEnabled,
                                     isCurrent: $0.isCurrent, result: $0.result)
        }
    }

    private func clearing(_ override: GameStreamOverride) -> GameStreamOverride {
        var result = override
        switch self {
        case .aspectRatio, .resolution:
            result.aspectRatio = nil
            result.resolution = nil
        case .frameRate: result.fps = nil
        case .maxBitrate: result.maxBitrateMbps = nil
        }
        return result
    }

    /// Settings' label for the resolution choice; Auto (or one no aspect ratio lists) as is.
    static func resolutionLabel(_ value: String, aspectRatio: String) -> String {
        StreamSettingsResolver.resolutionChoice(value: value, aspectRatio: aspectRatio)?.label ?? value
    }

    static func frameRateLabel(_ fps: Int) -> String {
        String(localized: "\(fps) FPS")
    }
}

/// One choice of a `GameStreamSettingsField`.
struct GameStreamSettingsChoice: Identifiable, Equatable {
    let id: String
    /// The value; for the Default choice, the global value it follows.
    let label: String
    let isDefault: Bool
    let isEnabled: Bool
    let isCurrent: Bool
    /// The game's settings once this is chosen.
    let result: GameStreamOverride
}

extension GameStreamOverride {
    /// Sets the aspect ratio, keeping the resolution when it exists in that shape and otherwise
    /// choosing Auto, as Settings does when its aspect ratio changes. Nil clears both.
    func choosingAspectRatio(_ aspectRatio: String?, global: AppSettings) -> GameStreamOverride {
        var updated = self
        guard let aspectRatio else {
            updated.aspectRatio = nil
            updated.resolution = nil
            return updated
        }
        let resolution = resolution ?? global.preferredResolution
        updated.aspectRatio = aspectRatio
        updated.resolution = StreamSettingsResolver.resolutionChoice(value: resolution, aspectRatio: aspectRatio) == nil
            ? "Auto" : resolution
        return updated
    }

    /// Sets the resolution, in the game's aspect ratio or else the global one. Nil clears both.
    func choosingResolution(_ resolution: String?, global: AppSettings) -> GameStreamOverride {
        var updated = self
        guard let resolution else {
            updated.aspectRatio = nil
            updated.resolution = nil
            return updated
        }
        updated.aspectRatio = aspectRatio ?? global.preferredAspectRatio
        updated.resolution = resolution
        return updated
    }
}

// MARK: - Touch sheet

/// Details › Edit for this game: the game's own resolution, frame rate and bitrate. Each picker's
/// first option follows the global setting; Reset to Default Settings clears them all.
struct GameStreamSettingsSheet: View {
    let game: CloudGame

    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            OpenNOWForm {
                Section {
                    picker(.aspectRatio)
                    picker(.resolution)
                } header: {
                    OpenNOWSectionHeader(String(localized: "Resolution"))
                }

                Section {
                    picker(.frameRate)
                } header: {
                    OpenNOWSectionHeader(String(localized: "Frame Rate"))
                } footer: {
                    OpenNOWFormFooter("Your plan's limits still apply at launch.")
                }

                Section {
                    picker(.maxBitrate)
                } header: {
                    OpenNOWSectionHeader(String(localized: "Max Bitrate"))
                } footer: {
                    OpenNOWFormFooter("Auto sizes the bitrate from the Quality in Settings → Streaming.")
                }

                Section {
                    Button("Reset to Default Settings", role: .destructive) {
                        store.resetGameStreamOverride(for: game)
                    }
                    .disabled(!store.hasGameStreamOverride(for: game))
                } footer: {
                    OpenNOWFormFooter("Everything else follows Settings → Streaming. Changes made during a stream to a setting this game has its own value for last only for that stream.")
                }
            }
            .navigationTitle(game.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func picker(_ field: GameStreamSettingsField) -> some View {
        let choices = field.choices(override: store.gameStreamOverride(for: game), global: store.settings,
                                    membershipTier: store.streamMembershipTier)
        let selection = Binding<String>(
            get: { choices.first(where: \.isCurrent)?.id ?? "default" },
            set: { id in
                guard let choice = choices.first(where: { $0.id == id }), choice.isEnabled else { return }
                store.setGameStreamOverride(choice.result, for: game)
            }
        )
        return OpenNOWSettingsPicker(
            field.title,
            selection: selection,
            options: choices.map { choice in
                OpenNOWOption(value: choice.id,
                              label: choice.isDefault ? String(localized: "Default · \(choice.label)") : choice.label,
                              isEnabled: choice.isEnabled)
            },
            presentation: .menu
        )
    }
}

// MARK: - Badge

/// "Custom" beside NEXT LAUNCH REQUESTS when the game has its own stream settings: `focus` ink
/// on `raisedStrong` with a seam, the chip's colours at caption size.
struct GameStreamCustomBadge: View {
    var fontSize: CGFloat = 11

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        Text("Custom")
            .font(OpenNOWFont.nunito(fontSize, .black, relativeTo: .caption))
            .foregroundStyle(theme.focus)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(theme.raisedStrong, in: Capsule())
            .overlay(Capsule().strokeBorder(theme.seam, lineWidth: 1))
            .accessibilityLabel("This game has its own stream settings")
    }
}
