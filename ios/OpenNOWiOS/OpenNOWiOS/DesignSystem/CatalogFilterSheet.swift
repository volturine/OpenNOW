import SwiftUI

/// How a catalog page lays out its games.
enum CatalogLayout: Hashable {
    case grid
    case list
}

/// One choice in a filter section: a store or a genre. `id` is the value the filter matches.
struct CatalogFilterChoice: Identifiable, Hashable {
    let id: String
    let title: String
    /// A store id whose mark the chip shows.
    var store: String?
    /// How many games the page would show with this choice, when the page knows.
    var count: Int?
}

/// What a catalog page's filters are set to. Library and Store each map their own criteria onto
/// it, so both use one sheet (§6.2, §6.3).
struct CatalogFilterValues<Sort: Hashable>: Equatable {
    var sort: Sort
    var store: String?
    var genre: String?
    var platform: String?
    var touchOnly = false

    var hasFilters: Bool { store != nil || genre != nil || platform != nil || touchOnly }
}

/// What a page offers in the sheet. Empty sections are left out; the platform section shows only
/// when there is more than one platform to choose from.
struct CatalogFilterOptions<Sort: Hashable> {
    var sorts: [OpenNOWOption<Sort>]
    var defaultSort: Sort
    var stores: [CatalogFilterChoice] = []
    var genres: [CatalogFilterChoice] = []
    var platforms: [CatalogFilterChoice] = []
    /// Offers "Touch controls", which keeps games whose catalog lists touchscreen support.
    var offersTouchFilter = false
}

/// The touch-mode "Filter & sort" sheet (§6.2), opened from the search row's filter button. It
/// replaces Library's Filter Library sheet, its sort and view menu and its launcher chips, and is
/// built so Store can use it too. Sections follow desktop `LibraryScreen.qml` (Sort, Store,
/// Genre), then the platform and touch filters iOS already had, then the layout.
struct CatalogFilterSheet<Sort: Hashable>: View {
    var title = "Filter & sort"
    @Binding var values: CatalogFilterValues<Sort>
    let options: CatalogFilterOptions<Sort>
    /// The page's layout, or nil when the page has only one.
    var layout: Binding<CatalogLayout>?

    @Environment(\.openNowTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dismiss) private var dismiss

    private var gutter: CGFloat { OpenNOWSpacing.gutter(horizontalSizeClass) }

    private var canReset: Bool { values.hasFilters || values.sort != options.defaultSort }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !options.sorts.isEmpty {
                        section("Sort") {
                            OpenNOWSegmented(selection: $values.sort, options: options.sorts, accessibilityLabel: "Sort")
                        }
                    }
                    if !options.stores.isEmpty {
                        choiceSection("Stores", allTitle: "All stores", choices: options.stores, selection: $values.store)
                    }
                    if !options.genres.isEmpty {
                        choiceSection("Genres", allTitle: "All genres", choices: options.genres, selection: $values.genre)
                    }
                    if options.platforms.count > 1 || values.platform != nil {
                        choiceSection("Platforms", allTitle: "All platforms", choices: options.platforms,
                                      selection: $values.platform)
                    }
                    if options.offersTouchFilter {
                        LabeledContent {
                            Toggle("Touch controls", isOn: $values.touchOnly)
                                .toggleStyle(.openNowSwitchOnly)
                        } label: {
                            OpenNOWSettingLabel("Touch controls",
                                                description: "Shows games whose catalog lists native touchscreen support.")
                        }
                        .labeledContentStyle(OpenNOWSettingsRowStyle(trailingOnCompact: true))
                        // A settings row, on the panel settings rows sit on.
                        .openNowGlass(radius: OpenNOWRadius.panel)
                    }
                    if let layout {
                        layoutSection(layout)
                    }
                    if canReset {
                        Button("Reset filters") {
                            values = CatalogFilterValues(sort: options.defaultSort)
                        }
                        .buttonStyle(.openNowSecondary)
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, gutter)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
        .background(theme.shell.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(theme.shell)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.openNow.sheetTitle)
                .tracking(OpenNOWTracking.sheetTitle)
                .foregroundStyle(theme.label)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Button {
                dismiss()
            } label: {
                Text("Done")
                    .font(.openNow.button)
                    .foregroundStyle(theme.focus)
                    .padding(.horizontal, 8)
                    .frame(minWidth: OpenNOWSpacing.hitTarget, minHeight: OpenNOWSpacing.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .openNowInteractive(RoundedRectangle(cornerRadius: OpenNOWRadius.control, style: .continuous))
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, gutter)
        .padding(.top, 20)
        .padding(.bottom, 8)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            OpenNOWSectionHeader(title)
            content()
        }
    }

    private func choiceSection(_ title: String, allTitle: String, choices: [CatalogFilterChoice],
                               selection: Binding<String?>) -> some View {
        // A value chosen earlier stays offered even when the page no longer lists it, so it can
        // still be seen and cleared.
        var shown = choices
        if let selected = selection.wrappedValue, !choices.contains(where: { $0.id == selected }) {
            shown.append(CatalogFilterChoice(id: selected, title: selected))
        }
        return section(title) {
            OpenNOWWrapLayout {
                OpenNOWChip(allTitle, isSelected: selection.wrappedValue == nil) {
                    selection.wrappedValue = nil
                }
                ForEach(shown) { choice in
                    OpenNOWChip(choice.title, count: choice.count, store: choice.store,
                                isSelected: selection.wrappedValue == choice.id) {
                        selection.wrappedValue = choice.id
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
        }
    }

    private func layoutSection(_ layout: Binding<CatalogLayout>) -> some View {
        section("Layout") {
            // Large text always uses the list (§1.2), so there is nothing to choose there.
            let locked = dynamicTypeSize.isAccessibilitySize
            OpenNOWSegmented(
                selection: locked ? .constant(.list) : layout,
                options: [OpenNOWOption(value: .grid, label: "Grid", isEnabled: !locked),
                          OpenNOWOption(value: .list, label: "List")],
                accessibilityLabel: "Layout")
            if locked {
                Text("Larger text sizes always use the list.")
                    .font(.openNow.caption)
                    .foregroundStyle(theme.textMuted)
            }
        }
    }
}
