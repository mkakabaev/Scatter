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
                highlighted(hit.item.displayName, matches: hit.titleMatches)
                    .font(.system(size: 17, weight: .medium))
                    // Concrete colors, not `.primary` / `.secondary`: vibrant ink over the material
                    // composites above the find pills regardless of renderer draw order.
                    .foregroundStyle(resolved(.labelColor))
                    .lineLimit(1)
                    .modifier(FindHighlightPills(fill: findHighlight))
                    .help(hit.item.displayName)
                subtitle
                    .font(.system(size: 13))
                    .foregroundStyle(resolved(.secondaryLabelColor))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .modifier(FindHighlightPills(fill: findHighlight))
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

    /// Collection name; for URL items append ` • {url}` with URL matches highlighted.
    private var subtitle: Text {
        let collection = Text(verbatim: hit.collectionName)
        guard hit.item.kind == .url else { return collection }
        if let url = hit.url, !url.isEmpty {
            return Text("\(collection)\(Text(verbatim: " • "))\(highlighted(url, matches: hit.urlMatches))")
        }
        guard let url = ItemURLResolver.resolve(hit.item)?.absoluteString, !url.isEmpty else {
            return collection
        }
        return Text(verbatim: "\(hit.collectionName) • \(url)")
    }

    /// Item swatch behind the icon only; selection never changes it.
    private var iconPlateFill: Color {
        hit.item.backgroundColor?.color ?? .clear
    }

    /// Matched spans: semibold dark ink on the system find highlight
    /// (shadowed pills on macOS 15+, flat run background on 14).
    private func highlighted(_ string: String, matches: [Range<String.Index>]) -> Text {
        var text = Text(verbatim: "")
        var cursor = string.startIndex
        for match in merged(matches) {
            if cursor < match.lowerBound {
                text = Text("\(text)\(Text(verbatim: String(string[cursor..<match.lowerBound])))")
            }
            text = Text("\(text)\(matchText(String(string[match])))")
            cursor = match.upperBound
        }
        if cursor < string.endIndex {
            text = Text("\(text)\(Text(verbatim: String(string[cursor...])))")
        }
        return text
    }

    private func matchText(_ string: String) -> Text {
        if #available(macOS 15.0, *) {
            return Text(verbatim: string)
                .fontWeight(.semibold)
                .foregroundStyle(Color.black)
                .customAttribute(FindHighlightRun())
        }
        var attributed = AttributedString(string)
        attributed.backgroundColor = findHighlight
        attributed.foregroundColor = .black
        return Text(attributed).fontWeight(.semibold)
    }

    /// Sorted, non-overlapping spans (direct + translit queries can overlap).
    private func merged(_ matches: [Range<String.Index>]) -> [Range<String.Index>] {
        var merged: [Range<String.Index>] = []
        for match in matches.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, match.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, match.upperBound)
            } else {
                merged.append(match)
            }
        }
        return merged
    }

    private var findHighlight: Color {
        resolved(.findHighlightColor)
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

/// Marks a title run to draw on a find-highlight pill.
@available(macOS 15.0, *)
private struct FindHighlightRun: TextAttribute {}

/// Rounded, lightly shadowed find-highlight pills behind `FindHighlightRun` runs (macOS 15+; no-op on 14).
private struct FindHighlightPills: ViewModifier {
    let fill: Color

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.textRenderer(FindHighlightRenderer(fill: fill))
        } else {
            content
        }
    }
}

@available(macOS 15.0, *)
private struct FindHighlightRenderer: TextRenderer {
    let fill: Color

    private static let padding = CGSize(width: 2, height: 1)
    private static let cornerRadius: CGFloat = 4
    private static let shadowRadius: CGFloat = 1
    /// Horizontal reach of the blurred shadow past the pill edge.
    private static let shadowExtent: CGFloat = shadowRadius * 2

    /// Pill padding plus horizontal room for the side shadows, so nothing clips at the text bounds.
    var displayPadding: EdgeInsets {
        let horizontal = Self.padding.width + Self.shadowExtent
        return EdgeInsets(
            top: Self.padding.height,
            leading: horizontal,
            bottom: Self.padding.height,
            trailing: horizontal
        )
    }

    /// Plain runs → pills → matched runs, so pills cover neighbouring glyph edges (Safari Find).
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let runs = layout.flatMap { $0 }
        for run in runs where run[FindHighlightRun.self] == nil {
            context.draw(run)
        }
        for rect in pillRects(in: layout) {
            drawPill(in: rect, context: context)
        }
        for run in runs where run[FindHighlightRun.self] != nil {
            context.draw(run)
        }
    }

    /// Padded match bounds per line; touching runs (e.g. font fallback splits) merge into one pill.
    private func pillRects(in layout: Text.Layout) -> [CGRect] {
        var rects: [CGRect] = []
        for line in layout {
            var current: CGRect?
            for run in line where run[FindHighlightRun.self] != nil {
                let rect = run.typographicBounds.rect
                    .insetBy(dx: -Self.padding.width, dy: -Self.padding.height)
                if let open = current, rect.minX <= open.maxX + 0.5 {
                    current = open.union(rect)
                } else {
                    if let open = current { rects.append(open) }
                    current = rect
                }
            }
            if let open = current { rects.append(open) }
        }
        return rects
    }

    /// Shadow clipped to the pill's own height, so it only shows at the left/right edges.
    private func drawPill(in rect: CGRect, context: GraphicsContext) {
        var pillContext = context
        pillContext.clip(to: Path(rect.insetBy(dx: -Self.shadowExtent, dy: 0)))
        pillContext.addFilter(.shadow(color: .black.opacity(0.35), radius: Self.shadowRadius))
        let pill = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        pillContext.fill(pill.path(in: rect), with: .color(fill))
    }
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
