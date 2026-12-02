import SwiftUI

/// S10 — Report a problem.
///
/// The order is deliberate: evidence first, then the form. Showing what will be attached before
/// asking for a description does two things — it tells the user they do not need to recall their
/// bitrate, and it surfaces a known-issue match before they spend three minutes writing up
/// something already on the board.
struct BugReportView: View {
    let deck: BugReportPreflightDeck
    let onSubmit: (BugReportDraft) async -> Result<String, Error>

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openNowTheme) private var theme

    @State private var draft = BugReportDraft()
    @State private var descriptionTouched = false
    @State private var isSubmitting = false
    @State private var isConfirmingSubmission = false
    @State private var failure: String?
    @State private var acceptedReference: String?
    @State private var reportIDCopied = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case title
        case description
    }

    var body: some View {
        NavigationStack {
            Group {
                if let acceptedReference {
                    acceptedView(reference: acceptedReference)
                } else {
                    form
                }
            }
            .navigationTitle("Report a Problem")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSubmitting)
                }
            }
        }
        .confirmationDialog(
            "Send report with diagnostics?",
            isPresented: $isConfirmingSubmission,
            titleVisibility: .visible
        ) {
            Button("Send Report") { submitConfirmed() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("OpenNOW will attach a redacted debugging file with recent app, API, queue, and stream logs. Account credentials, email addresses, device IDs, session IDs, and network addresses are removed.")
        }
    }

    // MARK: Form

    private var form: some View {
        OpenNOWForm {
            Section {
                ForEach(deck.items) { item in
                    preflightRow(item)
                }
            } header: {
                OpenNOWSectionHeader("We'll attach this")
            } footer: {
                OpenNOWFormFooter("Everything above is collected from this device. No account details, email address or IP address is included.")
            }

            if let knownIssue = deck.knownIssue {
                Section {
                    Toggle("This is different from that", isOn: $draft.overridesKnownIssue)
                } footer: {
                    OpenNOWFormFooter("\(knownIssue.value) is already known and being worked on. Send a report anyway if what you saw does not match it — say how it differs in the description.")
                }
            }

            Section {
                // The placeholder in `textMuted`, like the description's below (§7: never `textFaint`).
                TextField("Title", text: $draft.title,
                          prompt: Text("Title").foregroundColor(theme.textMuted))
                    .focused($focusedField, equals: .title)
                    .textInputAutocapitalization(.sentences)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .description }

                ZStack(alignment: .topLeading) {
                    if draft.description.isEmpty {
                        Text("What happened, what you were doing, and what you expected instead.")
                            .foregroundStyle(theme.textMuted)
                            .accessibilityHidden(true)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $draft.description)
                        .frame(minHeight: 140)
                        .focused($focusedField, equals: .description)
                        .scrollContentBackground(.hidden)
                        .accessibilityLabel("Description")
                        .accessibilityHint("What happened, what you were doing, and what you expected instead.")
                }
                .onChangeCompat(of: focusedField) { field in
                    // Validate after the first blur, not on every keystroke — a message that
                    // appears while you are still typing the first word is just noise.
                    if field != .description, !draft.description.isEmpty { descriptionTouched = true }
                }
            } header: {
                OpenNOWSectionHeader("What went wrong")
            } footer: {
                OpenNOWFormFooter { descriptionFooter }
            }

            Section {
            } header: {
                // The page's one action, as a primary capsule on the page rather than a form row:
                // in the header it sits outside the cell, whose rounded mask would flatten its ends.
                VStack(alignment: .leading, spacing: OpenNOWSpacing.md) {
                    Button {
                        requestSubmission()
                    } label: {
                        HStack(spacing: 8) {
                            if isSubmitting {
                                ProgressView()
                                    .tint(theme.faceText)
                                    .accessibilityHidden(true)
                            }
                            Text(isSubmitting ? "Sending…" : "Send Report")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.openNowPrimary)
                    .disabled(isSubmitting || blockingReason != nil)

                    if let blockingReason, !isSubmitting {
                        // A disabled button always says why. Guessing is worse than being told.
                        statusLine(blockingReason, systemImage: "info.circle", color: theme.textMuted)
                    }

                    if let failure {
                        statusLine(failure, systemImage: "exclamationmark.triangle.fill", color: theme.dangerText)
                    }
                }
                .textCase(nil)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            } footer: {
                Text("Reports are read by the developers of this build and may be quoted in a public issue. Don't include anything you would not post publicly.")
                    .font(.openNow.caption)
                    .foregroundStyle(theme.warningText)
            }
        }
    }

    private func preflightRow(_ item: BugReportPreflightItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: OpenNOWSpacing.md) {
            Image(systemName: isKnownIssue(item) ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isKnownIssue(item) ? theme.warningText : theme.focus)
                .accessibilityHidden(true)
            Text(item.label)
                .foregroundStyle(theme.textMuted)
            Spacer(minLength: OpenNOWSpacing.md)
            Text(item.value)
                .foregroundStyle(theme.label)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
        }
        .font(.openNow.caption)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.label): \(item.value)")
    }

    private func statusLine(_ text: String, systemImage: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .accessibilityHidden(true)
            Text(text)
                .font(.openNow.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    private func isKnownIssue(_ item: BugReportPreflightItem) -> Bool {
        if case .knownIssue = item.kind { return true }
        return false
    }

    @ViewBuilder
    private var descriptionFooter: some View {
        if let progress = BugReportValidation.descriptionProgress(draft.description) {
            Text(progress)
                .foregroundStyle(descriptionTouched && !draft.description.isEmpty
                                 ? theme.warningText
                                 : theme.textMuted)
                .monospacedDigit()
        } else {
            Label("Looks good", systemImage: "checkmark.circle")
                .foregroundStyle(theme.focus)
        }
    }

    /// Nil when the form can be sent. Otherwise the single most useful reason it cannot.
    private var blockingReason: String? {
        if let error = BugReportValidation.titleError(draft.title) { return error }
        if let error = BugReportValidation.descriptionError(draft.description) { return error }
        if let error = BugReportValidation.languageError(title: draft.title, description: draft.description) {
            return error
        }
        return nil
    }

    private func requestSubmission() {
        guard blockingReason == nil else { return }
        focusedField = nil
        isConfirmingSubmission = true
    }

    private func submitConfirmed() {
        guard blockingReason == nil else { return }
        isSubmitting = true
        failure = nil
        focusedField = nil
        Task {
            let result = await onSubmit(draft)
            isSubmitting = false
            switch result {
            case .success(let reference):
                Haptics.success()
                acceptedReference = reference
            case .failure(let error):
                Haptics.error()
                failure = error.localizedDescription
            }
        }
    }

    // MARK: Accepted

    private func acceptedView(reference: String) -> some View {
        VStack(spacing: OpenNOWSpacing.lg) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 52, weight: .medium))
                .foregroundStyle(theme.focus)
                .accessibilityHidden(true)
            Text("Report sent")
                .font(.openNow.sheetTitle)
                .tracking(OpenNOWTracking.sheetTitle)
                .foregroundStyle(theme.label)
                .accessibilityAddTraits(.isHeader)
            Text("Thanks — the developers have what they need to investigate.")
                .font(.openNow.body)
                .foregroundStyle(theme.textMuted)
                .multilineTextAlignment(.center)

            VStack(alignment: .leading, spacing: OpenNOWSpacing.sm) {
                Text("Report ID")
                    .openNowOverline()
                    .foregroundStyle(theme.textMuted)
                Text(reference)
                    .font(OpenNOWFont.mono(13, bold: false, relativeTo: .footnote))
                    .foregroundStyle(theme.label)
                    .textSelection(.enabled)
                    .accessibilityLabel("Report ID \(reference)")
                Button {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = reference
                    #endif
                    reportIDCopied = true
                    Haptics.success()
                } label: {
                    Label(reportIDCopied ? "Copied" : "Copy Report ID",
                          systemImage: reportIDCopied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.openNowSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(OpenNOWSpacing.md)
            .background(theme.panel, in: RoundedRectangle(cornerRadius: OpenNOWRadius.tile, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: OpenNOWRadius.tile, style: .continuous)
                    .strokeBorder(theme.seam, lineWidth: 1)
            }
            Spacer()
            Button { dismiss() } label: {
                Text("Done").frame(maxWidth: .infinity)
            }
            .buttonStyle(.openNowPrimary)
        }
        .padding(OpenNOWSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.shell.ignoresSafeArea())
        .accessibilityElement(children: .contain)
    }
}
