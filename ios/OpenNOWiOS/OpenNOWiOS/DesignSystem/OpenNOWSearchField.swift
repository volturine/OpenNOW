import SwiftUI

/// Page search (§2): 44 pt high, radius 10, `fieldFill` with a seam (a 1 pt `focus` border while
/// editing), a 16 pt Lucide search glyph and Nunito SemiBold 16 with a `textMuted` placeholder.
///
/// Pass `onFilter` to get the trailing 44 × 44 filter button (Lucide sliders); `isFilterActive`
/// adds the `focus` dot. ⌘F focuses the field from a hardware keyboard.
struct OpenNOWSearchField: View {
    @Binding var text: String
    let prompt: String
    var isFilterActive = false
    var onFilter: (() -> Void)?
    var focus: FocusState<Bool>.Binding?

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowInteractionPreview) private var preview
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var ownFocus: Bool

    init(text: Binding<String>, prompt: String, isFilterActive: Bool = false,
         focus: FocusState<Bool>.Binding? = nil, onFilter: (() -> Void)? = nil) {
        _text = text
        self.prompt = prompt
        self.isFilterActive = isFilterActive
        self.focus = focus
        self.onFilter = onFilter
    }

    private var focusBinding: FocusState<Bool>.Binding { focus ?? $ownFocus }
    private var isEditing: Bool { focusBinding.wrappedValue || preview == .focused }

    var body: some View {
        HStack(spacing: 8) {
            field
            if let onFilter {
                filterButton(onFilter)
            }
        }
        .opacity(isEnabled ? 1 : 0.45)
        .background {
            // ⌘F, for iPad keyboards. Invisible, but still in the responder chain.
            Button("Search") { focusBinding.wrappedValue = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private var field: some View {
        let shape = RoundedRectangle(cornerRadius: OpenNOWRadius.control, style: .continuous)
        return HStack(spacing: 10) {
            OpenNOWIcon(.search, size: 16)
                .foregroundStyle(theme.textMuted)
            ZStack(alignment: .leading) {
                if text.isEmpty {
                    Text(prompt)
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
                TextField("", text: $text)
                    .focused(focusBinding)
                    .foregroundStyle(theme.label)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityLabel(prompt)
            }
            .font(OpenNOWFont.nunito(16, .semiBold, relativeTo: .body))
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(theme.textMuted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, -10)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .frame(minHeight: OpenNOWSpacing.hitTarget)
        .background(theme.fieldFill, in: shape)
        .overlay(shape.strokeBorder(isEditing ? theme.focus : theme.seam, lineWidth: 1))
        .contentShape(shape)
        .onTapGesture { focusBinding.wrappedValue = true }
    }

    private func filterButton(_ action: @escaping () -> Void) -> some View {
        OpenNOWFieldButton(glyph: .sliders, accessibilityLabel: "Filters", showsDot: isFilterActive, action: action)
            .accessibilityValue(isFilterActive ? "Active" : "")
    }
}

/// The iPad header bar's search field (§4.5): 300 × 44 beside the session and profile chips.
struct OpenNOWHeaderSearchField: View {
    @Binding var text: String
    let prompt: String
    var focus: FocusState<Bool>.Binding?

    var body: some View {
        OpenNOWSearchField(text: $text, prompt: prompt, focus: focus)
            .frame(width: 300)
    }
}

/// A 44 × 44 square that sits beside a search field and matches it (`fieldFill`, seam, radius
/// 10): the field's own filter button, and page actions such as Library's Add Game.
/// `showsDot` adds the `focus` dot that marks active filters.
struct OpenNOWFieldButton: View {
    let glyph: OpenNOWGlyph
    let accessibilityLabel: String
    var showsDot = false
    let action: () -> Void

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OpenNOWRadius.control, style: .continuous)
        Button(action: action) {
            OpenNOWIcon(glyph, size: 18)
                .foregroundStyle(theme.label)
                .frame(width: 44, height: 44)
                .background(theme.fieldFill, in: shape)
                .overlay(shape.strokeBorder(theme.seam, lineWidth: 1))
                .overlay(alignment: .topTrailing) {
                    if showsDot {
                        Circle()
                            .fill(theme.focus)
                            .frame(width: 8, height: 8)
                            .padding(7)
                    }
                }
                .contentShape(shape)
                .openNowInteractive(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}
