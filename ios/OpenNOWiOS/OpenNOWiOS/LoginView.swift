import AuthenticationServices
import CoreImage.CIFilterBuiltins
import SwiftUI

struct LoginView: View {
    @Environment(\.openNowTheme) private var theme
    @EnvironmentObject private var store: OpenNOWStore
    @State private var signInTask: Task<Void, Never>?
    @State private var showingProviderChooser = false
    private let qrContext = CIContext()

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        VStack(alignment: .leading, spacing: 14) {
                            BrandLogoView(size: 68)
                            Text("Your games. Anywhere.")
                                .font(.openNow.heroTitle)
                                .tracking(OpenNOWTracking.heroTitle)
                                .foregroundStyle(theme.label)
                                .accessibilityAddTraits(.isHeader)
                            Text("Sign in to GeForce NOW to browse your library and start playing.")
                                .foregroundStyle(theme.textMuted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 24)
                    }

                    if let error = store.authError {
                        Section {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(theme.dangerText)
                        }
                    }

                    if let prompt = store.deviceLoginPrompt {
                        Section {
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .center, spacing: 24) {
                                    qrImage(for: prompt).frame(width: 180, height: 180)
                                    codeInstructions(prompt)
                                }
                                VStack(alignment: .leading, spacing: 16) {
                                    qrImage(for: prompt).frame(width: 180, height: 180)
                                    codeInstructions(prompt)
                                }
                            }
                            .padding(.vertical, 12)
                            HStack {
                                ProgressView()
                                Text(store.authenticationPhase ?? "Waiting for approval")
                                    .foregroundStyle(theme.textMuted)
                                Spacer()
                                Button("Cancel") { signInTask?.cancel() }
                            }
                        } header: {
                            OpenNOWSectionHeader("Finish sign-in")
                        }
                    } else {
                        Section {
                        Button {
                            showingProviderChooser = true
                        } label: {
                            HStack {
                                Label("Choose Provider", systemImage: "network")
                                Spacer()
                                Text(store.providers.first(where: { $0.idpId == store.settings.selectedProviderIdpId })?.displayName ?? "NVIDIA")
                                    .foregroundStyle(theme.textMuted)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(theme.textMuted)
                                    .accessibilityHidden(true)
                            }
                        }
                        .disabled(store.isAuthenticating)

                        #if os(tvOS)
                        if !store.tvAuthLogs.isEmpty {
                            DisclosureGroup("Authentication Log") {
                                ForEach(Array(store.tvAuthLogs.enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(OpenNOWFont.mono(13, bold: false, relativeTo: .footnote))
                                        .foregroundStyle(theme.textMuted)
                                }
                            }
                        }
                        #else
                        if !store.supportsNativeOAuth {
                            Label("Sign in is unavailable in this build.", systemImage: "lock.slash")
                                .foregroundStyle(theme.textMuted)
                        }
                        #endif

                        Button {
                            handleSignIn()
                        } label: {
                            HStack {
                                if store.isAuthenticating {
                                    ProgressView()
                                } else {
                                    Image(systemName: store.supportsNativeOAuth ? "person.badge.key" : "lock.slash")
                                }
                                Text(store.isAuthenticating ? "Connecting" : "Sign In with \(selectedProviderName)")
                            }
                        }
                        .disabled(store.isAuthenticating || !store.supportsNativeOAuth)

                        if (store.providers.first { $0.idpId == store.settings.selectedProviderIdpId }?.code ?? "NVIDIA").uppercased() == "NVIDIA" {
                            Button {
                                Haptics.medium()
                                signInTask?.cancel()
                                signInTask = Task { await store.signInWithCode() }
                            } label: {
                                Label("Sign in with a QR code", systemImage: "qrcode")
                            }
                            .disabled(store.isAuthenticating)
                        }

                        if let phase = store.authenticationPhase {
                            Label(phase, systemImage: "hourglass")
                                .foregroundStyle(theme.textMuted)
                        }
                        }
                    }
                }
                .openNowFormRows()
            }
            .listStyle(.insetGrouped)
            .background {
                RadialGradient(colors: [theme.focus.opacity(0.13), .clear], center: .topLeading,
                    startRadius: 20, endRadius: 520).ignoresSafeArea()
            }
            .openNowFormChrome()
            .navigationTitle("Sign In")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showingProviderChooser) {
                ProviderChooserSheet(
                    selectedProviderId: store.settings.selectedProviderIdpId,
                    onContinue: { provider in store.selectProvider(provider) }
                )
                .environmentObject(store)
            }
        }
    }

    private func handleSignIn() {
        Haptics.medium()
        signInTask?.cancel()
        signInTask = Task { await store.signIn() }
    }

    private var selectedProviderName: String {
        store.providers.first(where: { $0.idpId == store.settings.selectedProviderIdpId })?.displayName ?? "NVIDIA"
    }

    private func codeInstructions(_ prompt: DeviceLoginPrompt) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Scan with your phone or open the link, then enter this code.")
                .foregroundStyle(theme.textMuted)
            Text(prompt.userCode)
                .font(OpenNOWFont.mono(28, relativeTo: .title))
                .foregroundStyle(theme.label)
                .tracking(2).textSelection(.enabled)
            Link(destination: prompt.verificationURL) {
                Label("Open NVIDIA sign-in", systemImage: "arrow.up.right.square")
            }
            Text("Keep this screen open while approving sign-in.")
                .font(.openNow.caption).foregroundStyle(theme.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func qrImage(for prompt: DeviceLoginPrompt) -> some View {
        Group {
            if let image = makeQRCode(prompt.verificationURL.absoluteString) {
                Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
            } else {
                Image(systemName: "qrcode").resizable().scaledToFit()
            }
        }
        .padding(12)
        .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityLabel("QR code for NVIDIA sign-in")
    }

    private func makeQRCode(_ value: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(value.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let image = qrContext.createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}

struct ProviderChooserSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openNowTheme) private var theme
    @EnvironmentObject private var store: OpenNOWStore
    let selectedProviderId: String
    let onContinue: (LoginProvider) -> Void
    @State private var choiceId = ""

    private var choices: [LoginProvider] {
        store.providers
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(choices) { provider in
                        Button {
                            choiceId = provider.idpId
                        } label: {
                            HStack {
                                Text(provider.displayName)
                                    .foregroundStyle(theme.label)
                                Spacer()
                                if choiceId == provider.idpId {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(theme.focus)
                                }
                            }
                        }
                    }
                } footer: {
                    OpenNOWFormFooter("Choose the GeForce NOW service that holds your account.")
                }
                .openNowFormRows()
            }
            .openNowFormChrome()
            .navigationTitle("Choose Provider")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Continue") {
                        guard let provider = choices.first(where: { $0.idpId == choiceId }) else { return }
                        onContinue(provider)
                        dismiss()
                    }
                    .disabled(!choices.contains(where: { $0.idpId == choiceId }))
                }
            }
            .task {
                choiceId = selectedProviderId
                await store.refreshProviders()
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

#Preview {
    LoginView()
        .environmentObject(OpenNOWStore())
}
