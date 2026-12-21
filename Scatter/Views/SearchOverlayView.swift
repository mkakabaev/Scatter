import SwiftUI
import AppKit

struct SearchOverlayView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme

    let session: AppStore.SearchSession

    private let cornerRadius: CGFloat = 24
    /// Results list padding on all sides; also the gap kept past the selected row when scrolling.
    private static let listEdgeGap: CGFloat = 8
    nonisolated private static let resultsScrollSpace = "searchResultsScroll"

    /// Layout readings for `reveal`; a plain class so scrolling doesn't re-render the overlay.
    private final class ScrollMetrics {
        var rowHeight: CGFloat = 0
        var viewportHeight: CGFloat = 0
        /// First row's top edge in viewport coordinates (moves as the list scrolls).
        var contentTop: CGFloat = 0
    }

    @State private var scrollMetrics = ScrollMetrics()

    var body: some View {
        ZStack {
            Color.clear
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { store.clearSearch() }

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.secondary)
                    SearchTextField(
                        text: Binding(
                            get: { session.query },
                            set: { store.setSearchQuery($0) }
                        ),
                        onSubmit: openSelected
                    )
                    .frame(height: 30)
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 14)

                Divider()
                    .opacity(0.55)

                if store.searchResults.isEmpty {
                    Text(emptyMessage)
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(store.searchResults) { hit in
                                    SearchResultRow(
                                        hit: hit,
                                        isSelected: session.selectedItemID == hit.item.id,
                                        cornerRadius: cornerRadius - Self.listEdgeGap
                                    )
                                    .id(hit.item.id)
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                                        scrollMetrics.rowHeight = $0
                                    }
                                    .onTapGesture { open(hit) }
                                }
                            }
                            .onGeometryChange(for: CGFloat.self) {
                                $0.frame(in: .named(Self.resultsScrollSpace)).minY
                            } action: {
                                scrollMetrics.contentTop = $0
                            }
                            .padding(Self.listEdgeGap)
                        }
                        .coordinateSpace(.named(Self.resultsScrollSpace))
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                            scrollMetrics.viewportHeight = $0
                        }
                        .onChange(of: session.selectedItemID) { _, newID in
                            guard let newID else { return }
                            reveal(newID, proxy: proxy)
                        }
                    }
                }
            }
            .frame(maxWidth: 560, maxHeight: 440)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.22), radius: 28, y: 12)
            .padding(28)
        }
    }

    private var borderColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.12)
            : Color.black.opacity(0.08)
    }

    private var emptyMessage: String {
        let q = session.query.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty ? "Type to search" : "No matches for “\(q)”"
    }

    /// Scrolls only when the row is within `listEdgeGap` of an edge, then parks it at that inset.
    /// Rows are uniform height, so the row's position follows from its index.
    private func reveal(_ id: UUID, proxy: ScrollViewProxy) {
        let rowHeight = scrollMetrics.rowHeight
        let viewportHeight = scrollMetrics.viewportHeight
        guard rowHeight > 0, viewportHeight > rowHeight,
              let index = store.searchResults.firstIndex(where: { $0.item.id == id }) else {
            proxy.scrollTo(id, anchor: nil)
            return
        }
        // `scrollTo` aligns the row's anchor point with the viewport's, so row top = anchor.y × slack.
        let slack = viewportHeight - rowHeight
        let peek = min(Self.listEdgeGap, slack / 2)
        let rowTop = scrollMetrics.contentTop + CGFloat(index) * rowHeight
        if rowTop < peek {
            proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: peek / slack))
        } else if rowTop + rowHeight > viewportHeight - peek {
            proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 1 - peek / slack))
        }
    }

    private func openSelected() {
        guard let id = session.selectedItemID,
              let hit = store.searchResults.first(where: { $0.item.id == id }) else { return }
        open(hit)
    }

    private func open(_ hit: SearchHit) {
        let flags = NSEvent.modifierFlags
        let keepOpen = flags.contains(.option)
        if flags.contains(.command) {
            LauncherOpen.reveal(hit.item, store: store, policy: .respectOption)
        } else {
            LauncherOpen.open(hit.item, store: store, policy: .respectOption)
        }
        if !keepOpen {
            store.clearSearch()
        }
    }
}

private struct SearchResultRow: View {
    @Environment(\.colorScheme) private var colorScheme

    let hit: SearchHit
    let isSelected: Bool
    /// Concentric with the overlay: overlay radius minus the list's edge gap.
    let cornerRadius: CGFloat

    private let iconSize: CGFloat = 40
    /// Swatch plate margin around the icon (always reserved so rows align).
    private let iconPlateInset: CGFloat = 4
    private var iconPlateCornerRadius: CGFloat { cornerRadius - rowInset }

    var body: some View {
        HStack(spacing: 8) {
            LauncherItemIconView(item: hit.item, size: iconSize)
                .padding(iconPlateInset)
                .background(
                    RoundedRectangle(cornerRadius: iconPlateCornerRadius, style: .continuous)
                        .fill(iconPlateFill)
                )
            VStack(alignment: .leading, spacing: 0) {
                Text(highlightedTitle)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .help(hit.item.displayName)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, rowInset)
        .padding(.trailing, 10)
        .padding(.vertical, rowInset)
        .background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(selectionFill)
        )
        .contentShape(Rectangle())
    }

    /// Collection name; for URL items append ` • {url}`.
    private var subtitle: String {
        guard hit.item.kind == .url else { return hit.collectionName }
        let url = hit.item.urlString ?? ItemURLResolver.resolve(hit.item)?.absoluteString
        guard let url, !url.isEmpty else { return hit.collectionName }
        return "\(hit.collectionName) • \(url)"
    }

    /// Item swatch behind the icon only; selection never changes it.
    private var iconPlateFill: Color {
        hit.item.backgroundColor?.color ?? .clear
    }

    /// Title with matched spans in the system accent ink.
    private var highlightedTitle: AttributedString {
        var attributed = AttributedString(hit.item.displayName)
        for match in hit.titleMatches {
            guard let range = Range(match, in: attributed) else { continue }
            attributed[range].foregroundColor = .accentColor
        }
        return attributed
    }

    private var selectionFill: Color {
        isSelected ? resolved(.selectedControlColor) : .clear
    }

    /// Dynamic system color resolved for the overlay’s (system) appearance, not the canvas fill.
    private func resolved(_ color: NSColor) -> Color {
        var value = color
        NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            value = color.usingColorSpace(.sRGB) ?? color
        }
        return Color(nsColor: value)
    }

    /// Row edge → icon plate; plate corners stay concentric with the row.
    private let rowInset: CGFloat = 3.5
}

/// Plain AppKit field: caret at end, never selects the whole query on focus.
private struct SearchTextField: NSViewRepresentable {
    @Binding var text: String
    var onSubmit: () -> Void

    private static let fontSize: CGFloat = 24

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onSubmit: onSubmit)
    }

    func makeNSView(context: Context) -> SearchNSTextField {
        let field = SearchNSTextField(string: text)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = context.coordinator
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        Self.applyChrome(to: field)
        DispatchQueue.main.async {
            context.coordinator.focusCaretAtEnd(in: field)
        }
        return field
    }

    func updateNSView(_ field: SearchNSTextField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.onSubmit = onSubmit
        // Parent re-renders on search-highlight changes; re-applying chrome must not move the caret.
        let savedRange = field.currentEditor()?.selectedRange
        Self.applyChrome(to: field)
        if field.stringValue != text {
            field.stringValue = text
            field.currentEditor()?.selectedRange = NSRange(location: text.utf16.count, length: 0)
        } else if let savedRange {
            field.currentEditor()?.selectedRange = savedRange
        }
    }

    private static func applyChrome(to field: SearchNSTextField) {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        field.font = font
        field.textColor = .labelColor
        field.placeholderAttributedString = NSAttributedString(
            string: "Search all collections",
            attributes: [
                .foregroundColor: NSColor.secondaryLabelColor,
                .font: font
            ]
        )
        if let editor = field.currentEditor() as? NSTextView {
            FieldEditorStyle.apply(editor)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var onSubmit: () -> Void

        init(text: Binding<String>, onSubmit: @escaping () -> Void) {
            self.text = text
            self.onSubmit = onSubmit
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                onSubmit()
                return true
            }
            return false
        }

        @MainActor
        fileprivate func focusCaretAtEnd(in field: SearchNSTextField) {
            guard let window = field.window else { return }
            window.makeFirstResponder(field)
        }
    }
}
