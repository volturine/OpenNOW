import SwiftUI

/// Settings › Account › Session History. Pushed onto the Settings stack, so it has no stack of
/// its own.
struct StreamSessionsView: View {
    @ObservedObject var history: StreamSessionHistoryStore

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        Group {
            if history.records.isEmpty {
                // Centred, and scrollable when large text makes it taller than the page.
                GeometryReader { proxy in
                    ScrollView {
                        OpenNOWEmptyState("Your sessions will appear here", systemImage: "clock.arrow.circlepath") {
                            Text("See how long you played and how your battery changed. History is saved on this device.")
                        } actions: {
                            EmptyView()
                        }
                        .frame(minHeight: proxy.size.height)
                    }
                }
                .background(theme.shell.ignoresSafeArea())
            } else {
                List {
                    Section {
                        ForEach(history.records) { record in
                            NavigationLink {
                                details(record)
                            } label: {
                                row(record)
                            }
                            .deleteDisabled(record.endedAt == nil)
                        }
                        .onDelete(perform: history.delete)
                    }
                    .openNowFormRows()
                }
                .listStyle(.insetGrouped)
                .openNowFormChrome()
            }
        }
        .navigationTitle("Session History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if !history.records.isEmpty { EditButton() } }
    }

    /// Title, start date, then the duration and battery change in mono (§6.9).
    private func row(_ record: StreamSessionRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(record.gameTitle)
                .font(.openNow.rowTitle)
                .foregroundStyle(theme.label)
            Text(record.startedAt.formatted(date: .abbreviated, time: .shortened))
                .font(.openNow.caption)
                .foregroundStyle(theme.textMuted)
            Text("\(record.durationText) · \(record.battery.changeText)")
                .font(.openNow.monoSubtitle)
                .tracking(OpenNOWTracking.monoSubtitle)
                .foregroundStyle(theme.label)
            if record.endedAt == nil || record.interrupted {
                Text(record.status)
                    .font(.openNow.caption)
                    .foregroundStyle(theme.textMuted)
            }
        }
        .padding(.vertical, 6)
    }

    private func details(_ record: StreamSessionRecord) -> some View {
        OpenNOWForm {
            Section {
                LabeledContent("Game", value: record.gameTitle)
                LabeledContent("Started", value: record.startedAt.formatted(date: .abbreviated, time: .shortened))
                if let end = record.endedAt {
                    LabeledContent(record.interrupted ? "Last recorded" : "Ended",
                                   value: end.formatted(date: .abbreviated, time: .shortened))
                }
                LabeledContent("Duration", value: record.durationText)
                LabeledContent("Status", value: record.status)
            } header: {
                OpenNOWSectionHeader("Session")
            }
            Section {
                LabeledContent("At start", value: percent(record.battery.startPercent))
                LabeledContent(record.endedAt == nil ? "Current" : record.interrupted ? "Last recorded" : "At end",
                               value: percent(record.battery.currentPercent))
                LabeledContent("Battery change", value: record.battery.changeText)
                LabeledContent("Charging during session", value: record.battery.includedCharging ? "Yes" : "No")
            } header: {
                OpenNOWSectionHeader("Battery")
            } footer: {
                OpenNOWFormFooter("Battery change compares the first available percentage with the latest reading. Sessions that include charging show the net change.")
            }
            Section {
                LabeledContent("Resolution", value: record.resolution)
                LabeledContent("Frame rate", value: "\(record.targetFPS) FPS")
                LabeledContent("Codec", value: record.codec)
                LabeledContent("HDR", value: record.hdr ? "On" : "Off")
                LabeledContent("Connection", value: record.transport)
            } header: {
                OpenNOWSectionHeader("Requested stream")
            }
        }
        .navigationTitle(record.gameTitle)
    }

    private func percent(_ value: Int?) -> String { value.map { "\($0)%" } ?? "Unavailable" }
}
