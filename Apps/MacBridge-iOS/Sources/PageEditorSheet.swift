import BridgeDesign
import CompanionHost
import CompanionRenderer
import SwiftUI

/// New Page, and Edit Page for an existing page (design S23NewPage,
/// S23Search, S23Edit, P23NewPage). The name and icon start filled in, so
/// Add works straight away; the icon is saved as its SF Symbol name.
/// Icons are searched with the system search field at the bottom.
struct PageEditorSheet: View {
    enum Mode: Equatable {
        /// A new page; `number` is its place ("Page 4 of 4").
        case new(number: Int)
        case edit
    }

    let mode: Mode
    let save: (_ name: String, _ symbol: String) -> Void
    @State private var name: String
    @State private var symbol: String
    @State private var search = ""
    @FocusState private var nameFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColour) private var appColour

    init(mode: Mode, name: String, symbol: String, save: @escaping (_ name: String, _ symbol: String) -> Void) {
        self.mode = mode
        self.save = save
        _name = State(initialValue: String(name.prefix(DashboardsModel.maxPageNameLength)))
        _symbol = State(initialValue: symbol)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !trimmedName.isEmpty }
    private var results: [PageSymbols.Group] { PageSymbols.search(search) }
    /// The chosen icon's name; a symbol from elsewhere shows its own name.
    private var iconName: String { PageSymbols.icon(for: symbol)?.name ?? symbol }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.block) {
                    choice
                    if results.isEmpty {
                        noIcons
                    } else {
                        ForEach(results) { group in
                            iconGroup(group)
                        }
                    }
                }
                .padding(.horizontal, Theme.Spacing.margin)
                .padding(.bottom, Theme.Spacing.section)
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(BottomSearch(text: $search))
            .sensoryFeedback(.selection, trigger: symbol)
            .background(Theme.sheet)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .presentationDetents([.large])
        // A form sheet on iPad (P23NewPage).
        .presentationSizing(.form)
    }

    // MARK: - Parts

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Close", systemImage: "xmark") { dismiss() }
        }
        ToolbarItem(placement: .principal) {
            VStack(spacing: 0) {
                Text(mode == .edit ? "Edit Page" : "New Page")
                    .font(.headline)
                if case let .new(number) = mode {
                    Text("Page \(number) of \(DashboardsModel.maxPages)")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
            .accessibilityElement(children: .combine)
        }
        ToolbarItem(placement: .confirmationAction) {
            Button(mode == .edit ? "Save" : "Add", action: commit)
                .buttonStyle(.borderedProminent)
                .disabled(!canSave)
        }
    }

    /// The chosen icon on a tile in the app colour, the name, and "Icon: Chart".
    private var choice: some View {
        HStack(spacing: Theme.Spacing.block) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(appColour.onFill)
                .frame(width: 68, height: 68)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(appColour.fill))
                .contentTransition(.symbolEffect(.replace))
                .accessibilityLabel(Text("Icon: \(iconName)"))
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                TextField("Page name", text: $name)
                    .font(.body.weight(.semibold))
                    .focused($nameFocused)
                    .submitLabel(.done)
                    .onSubmit(commit)
                    .onChange(of: name) { _, new in
                        if new.count > DashboardsModel.maxPageNameLength { name = String(new.prefix(DashboardsModel.maxPageNameLength)) }
                    }
                    .padding(.horizontal, Theme.Spacing.margin)
                    .frame(minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.tertiaryFill))
                    .accessibilityLabel("Page name")
                Text("Icon: \(iconName)")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(.leading, Theme.Spacing.margin)
                    .accessibilityHidden(true)
            }
        }
        .padding(.top, Theme.Spacing.related)
    }

    /// A group's title, then its icons in a card; the chosen one filled.
    private func iconGroup(_ group: PageSymbols.Group) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.close) {
            Text(group.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.secondaryLabel)
                .padding(.horizontal, Theme.Spacing.medium)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 2)], spacing: 2) {
                ForEach(group.icons) { icon in
                    iconCell(icon)
                }
            }
            .padding(Theme.Spacing.close)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.message, style: .continuous).fill(Theme.sheetCard))
        }
    }

    private func iconCell(_ icon: PageSymbols.Icon) -> some View {
        let chosen = icon.symbol == symbol
        return Button {
            symbol = icon.symbol
        } label: {
            Image(systemName: icon.symbol)
                .font(.title3)
                .foregroundStyle(chosen ? appColour.onFill : Theme.label)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(chosen ? appColour.fill : .clear))
                .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(icon.name)
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }

    private var noIcons: some View {
        VStack(spacing: Theme.Spacing.tight) {
            Text("No icons found")
                .font(.headline)
            Text("Try another word, such as chart, music or home.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, Theme.Spacing.margin)
    }

    private func commit() {
        guard canSave else { return }
        save(trimmedName, symbol)
        dismiss()
    }
}

/// The system search field in the bottom toolbar (iOS 26); on earlier
/// iOS, under the title.
private struct BottomSearch: ViewModifier {
    @Binding var text: String

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .searchable(text: $text, prompt: Text("Search icons"))
                .toolbar { DefaultToolbarItem(kind: .search, placement: .bottomBar) }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } else {
            content
                .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search icons"))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }
}

#Preview("New Page") {
    Color.clear.sheet(isPresented: .constant(true)) {
        PageEditorSheet(mode: .new(number: 3), name: "Page 3", symbol: DashboardsModel.defaultPageSymbol) { _, _ in }
    }
}
