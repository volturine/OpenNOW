import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// The API calls this session has made, readable in the app.
///
/// The export already existed, but it produces a wall of text you have to send somewhere to read.
/// When a launch fails the useful question is usually "which call returned what", and answering it
/// on the device beats round-tripping a paste link. Everything here is already sanitised by
/// `DiagnosticsSanitizer` before it is stored, so nothing sensitive can reach the screen either.
struct DebugLogView: View {
    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.openNowTheme) private var theme
    @State private var entries: [DiagnosticsTraceEntry] = []
    @State private var lifecycleEvents: [DebugLifecycleEvent] = []
    @State private var query = ""
    @State private var failuresOnly = false
    @State private var loaded = false

    private var visibleEntries: [DiagnosticsTraceEntry] {
        entries
            .filter { !failuresOnly || $0.failed }
            .filter { $0.matches(query) }
    }

    private var visibleLifecycleEvents: [DebugLifecycleEvent] {
        lifecycleEvents.reversed().filter {
            query.isEmpty || $0.category.localizedCaseInsensitiveContains(query)
                || $0.message.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        List {
            Group {
                if !failuresOnly && !visibleLifecycleEvents.isEmpty {
                    Section {
                        ForEach(visibleLifecycleEvents) { event in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(event.category)
                                        .openNowOverline()
                                        .foregroundStyle(theme.focus)
                                    Spacer()
                                    Text(event.timestamp, style: .time)
                                        .font(OpenNOWFont.mono(11, bold: false, relativeTo: .caption2))
                                        .foregroundStyle(theme.textMuted)
                                }
                                Text(event.message)
                                    .font(.openNow.body)
                                    .foregroundStyle(theme.label)
                                    .textSelection(.enabled)
                            }
                        }
                    } header: {
                        OpenNOWSectionHeader("Session Timeline")
                    }
                }
                if !entries.isEmpty {
                    Section {
                        Toggle("Failures only", isOn: $failuresOnly)
                    } footer: {
                        OpenNOWFormFooter("\(visibleEntries.count) of \(entries.count) calls. Addresses, tokens and identifiers are already removed.")
                            .monospacedDigit()
                    }
                }

                if visibleEntries.isEmpty {
                    if visibleLifecycleEvents.isEmpty || failuresOnly {
                    Section {
                        if !loaded {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Reading log…").foregroundStyle(theme.textMuted)
                            }
                        } else {
                            OpenNOWUnavailableView(
                                entries.isEmpty ? "Nothing logged yet" : "No matching calls",
                                systemImage: entries.isEmpty ? "text.append" : "magnifyingglass"
                            ) {
                                Text(entries.isEmpty
                                     ? "Calls appear here as OpenNOW talks to GeForce NOW. Try loading the catalog or starting a session."
                                     : "Try a different search, or turn off Failures only.")
                            }
                        }
                    }
                    }
                } else {
                    Section {
                        ForEach(visibleEntries) { entry in
                            NavigationLink {
                                DebugLogDetailView(entry: entry)
                            } label: {
                                row(entry)
                            }
                        }
                    } header: {
                        OpenNOWSectionHeader("API Calls")
                    }
                }
            }
            .openNowFormRows()
        }
        .openNowFormChrome()
        .searchable(text: $query, prompt: "Filter by source, path or status")
        .navigationTitle("Network Log")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .task { await reload() }
    }

    private func row(_ entry: DiagnosticsTraceEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: OpenNOWSpacing.md) {
            Text(entry.statusCode > 0 ? "\(entry.statusCode)" : "—")
                .font(OpenNOWFont.mono(12, relativeTo: .caption))
                .foregroundStyle(entry.failed ? theme.dangerText : theme.focus)
                .frame(minWidth: 34, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                Text(entry.shortPath)
                    .font(.openNow.body)
                    .foregroundStyle(theme.label)
                    .lineLimit(1)
                    .truncationMode(.head)
                Text("\(entry.method) · \(entry.source)")
                    .font(.openNow.caption)
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text("\(entry.durationMs) ms")
                .font(OpenNOWFont.mono(11, bold: false, relativeTo: .caption2))
                .foregroundStyle(theme.textMuted)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.method) \(entry.shortPath)")
        .accessibilityValue(
            "\(entry.failed ? "Failed, " : "")status \(entry.statusCode), \(entry.durationMs) milliseconds, from \(entry.source)"
        )
    }

    private func reload() async {
        entries = await DiagnosticsHTTPTraceStore.shared.recentEntries()
        lifecycleEvents = store.debugEventSnapshot()
        loaded = true
    }
}

private struct DebugLogDetailView: View {
    let entry: DiagnosticsTraceEntry

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            Text(entry.rendered)
                .font(OpenNOWFont.mono(12, bold: false, relativeTo: .caption))
                .foregroundStyle(theme.label)
                .textSelection(.enabled)
                .padding(OpenNOWSpacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(theme.shell.ignoresSafeArea())
        .navigationTitle(entry.shortPath)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = entry.rendered
                    #endif
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
            }
        }
    }
}
