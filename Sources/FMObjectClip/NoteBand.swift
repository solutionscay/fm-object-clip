import AppKit
import SwiftUI

/// The note of the selected clip, between the top bar and the code. A long note shows 3 lines and Show more.
struct NoteBand: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var scheme
    let note: String
    /// The toolbar search: the band highlights it in the note.
    let search: String
    /// The largest height of the band. The text scrolls when the open note needs more.
    let maxHeight: CGFloat

    /// The choice of the user (Show more or Show less), or nil to follow the search match.
    @State private var opened: Bool?
    @State private var heights: [Measure: CGFloat] = [:]
    @State private var hover = false
    @FocusState private var pencilFocused: Bool

    private static let collapsedLines = 3
    /// The vertical padding of the band and the Show less button.
    private static let chrome: CGFloat = 16 + 18

    enum Measure { case full, collapsed, width }

    private func height(_ kind: Measure) -> CGFloat { heights[kind] ?? 0 }
    private var truncated: Bool { height(.full) > height(.collapsed) + 1 }
    private var maxTextHeight: CGFloat { max(maxHeight - Self.chrome, height(.collapsed)) }

    var body: some View {
        let ranges = NoteText.matches(of: search, in: note)
        let match = place(of: ranges.first, width: height(.width))
        let expanded = opened ?? (match?.hidden == true)
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "note.text")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(width: 36, height: 17)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                noteText(NoteText.attributed(note, highlighting: ranges), expanded: expanded, match: ranges.first)
                    .background(alignment: .topLeading) { measures }
                if truncated {
                    Button(expanded ? "Show less" : "Show more") { opened = !expanded }
                        .buttonStyle(.link).font(.system(size: 12))
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            Spacer(minLength: 0)
            // Always in the layout, so that the text and the code do not move when the pointer comes.
            editButton.frame(width: 22, height: 17)
        }
        .padding(.leading, 12).padding(.trailing, 16).padding(.vertical, 8)
        .background(Color.primary.opacity(scheme == .dark ? 0.065 : 0.07),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        // Simultaneous, so that a single click on a link does not wait for a second click.
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.startRename() })
        .help("Double-click to edit info")
        .onPreferenceChange(HeightKey.self) { heights = $0 }
        // A new search can match a hidden line: open the note again, also after Show less.
        .onChange(of: search) { _ in if opened == false { opened = nil } }
        // Without an explicit action, a click on a link does nothing here.
        .environment(\.openURL, NoteText.linkAction())
    }

    private var editButton: some View {
        Button(action: model.startRename) {
            Image(systemName: "pencil")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.secondary)
                .frame(width: 22, height: 22)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help("Edit Info…")
        .accessibilityLabel("Edit Info")
        .focused($pencilFocused)
        .opacity(hover || pencilFocused ? 1 : 0)
    }

    @ViewBuilder private func noteText(_ text: AttributedString, expanded: Bool, match: Range<String.Index>?) -> some View {
        if expanded && height(.full) > maxTextHeight {
            ScrollViewReader { proxy in
                ScrollView {
                    noteElement(text)
                        .background {
                            // A mark at the first match, to scroll to it. The width here is less than the width of the
                            // band when the scroll bar always shows.
                            GeometryReader { geo in
                                // A spacer, not padding: scrollTo would center the mark with its padding.
                                VStack(spacing: 0) {
                                    Color.clear.frame(height: place(of: match, width: geo.size.width)?.midY ?? 0)
                                    Color.clear.frame(height: 1).id(Self.matchID)
                                }
                            }
                        }
                }
                .modifier(VisibleScroller())
                .onAppear { showMatch(proxy) }
                .onChange(of: match) { _ in showMatch(proxy) }
            }
            .frame(height: maxTextHeight)
        } else {
            noteElement(text).lineLimit(expanded ? nil : Self.collapsedLines)
        }
    }

    /// Only the text: Show more and the pencil stay separate buttons. Not on the scroll view, which has no value.
    private func noteElement(_ text: AttributedString) -> some View {
        styled(Text(text))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Note")
            .accessibilityValue(note)
            .accessibilityAction(named: "Edit Info…", model.startRename)
            .accessibilitySortPriority(1)
    }

    private func place(of match: Range<String.Index>?, width: CGFloat) -> NoteLayout.Place? {
        match.flatMap { NoteLayout.place(of: $0, in: note, width: width, lines: Self.collapsedLines) }
    }

    private func showMatch(_ proxy: ScrollViewProxy) {
        if opened == nil { proxy.scrollTo(Self.matchID, anchor: .center) }
    }

    private static let matchID = "match"

    /// Shows that an open note has more text than the band.
    private struct VisibleScroller: ViewModifier {
        func body(content: Content) -> some View {
            if #available(macOS 14.0, *) {
                content.scrollIndicators(.visible).scrollIndicatorsFlash(onAppear: true)
            } else {
                content.scrollIndicators(.visible)
            }
        }
    }

    private func styled(_ text: Text) -> some View {
        text.font(.system(size: 13)).foregroundStyle(.primary).lineSpacing(1)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Invisible copies of the text at the same width. Their heights tell if 3 lines hide a part of the note.
    private var measures: some View {
        ZStack(alignment: .topLeading) {
            measure(.full, note)
            measure(.collapsed, note, lines: Self.collapsedLines)
            GeometryReader { Color.clear.preference(key: HeightKey.self, value: [.width: $0.size.width]) }
        }
        .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }

    private func measure(_ kind: Measure, _ text: String, lines: Int? = nil) -> some View {
        styled(Text(verbatim: text)).lineLimit(lines)
            .background(GeometryReader { Color.clear.preference(key: HeightKey.self, value: [kind: $0.size.height]) })
    }

    private struct HeightKey: PreferenceKey {
        static var defaultValue: [Measure: CGFloat] { [:] }
        static func reduce(value: inout [Measure: CGFloat], nextValue: () -> [Measure: CGFloat]) {
            value.merge(nextValue()) { $1 }
        }
    }
}

/// The text of the note band: links and search matches. No Markdown, because `*` and `_` are common in FileMaker names.
enum NoteText {
    /// All the places of the search text, with the rules of `HistoryEntry.matchesNote`.
    static func matches(of search: String, in note: String) -> [Range<String.Index>] {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }
        var result: [Range<String.Index>] = []
        var start = note.startIndex
        while let range = note.range(of: text, options: .caseInsensitive, range: start..<note.endIndex, locale: .current),
              !range.isEmpty {
            result.append(range)
            start = range.upperBound
        }
        return result
    }

    /// Not file: or an app scheme: a note can come from another person, in a backup.
    /// A web link must have a host, and its port must be 1 to 65535 if it has one.
    static func canOpen(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "mailto": return true
        case "http", "https":
            guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), let text = parts.string,
                  parts.host?.isEmpty == false else { return false }
            // The text of the port, because `port` is nil for a number that is too large.
            guard let port = parts.rangeOfPort.map({ text[$0] }), !port.isEmpty else { return true }
            return (1...65535).contains(Int(port) ?? 0)
        default: return false
        }
    }

    /// Opens a link of the note in the default app for it. Tests give another opener.
    static func linkAction(opener: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) -> OpenURLAction {
        OpenURLAction { url in canOpen(url) && opener(url) ? .handled : .discarded }
    }

    static func attributed(_ note: String, highlighting ranges: [Range<String.Index>] = []) -> AttributedString {
        var result = AttributedString(note)
        let all = NSRange(note.startIndex..., in: note)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for match in detector?.matches(in: note, range: all) ?? [] {
            guard let url = match.url, canOpen(url),
                  let range = Range(match.range, in: result) else { continue }
            result[range].link = url
            result[range].foregroundColor = .accentColor
            result[range].underlineStyle = .single
        }
        for match in ranges {
            guard let range = Range(NSRange(match, in: note), in: result) else { continue }
            result[range].backgroundColor = Color(nsColor: .systemYellow).opacity(0.5)
            result[range].foregroundColor = .primary  // blue link text on the highlight is hard to read in dark mode
        }
        return result
    }
}

/// Finds a search match in the lines of the note band. SwiftUI does not tell where a range of a Text is (before
/// macOS 14), so TextKit lays out the full note with the font, the line spacing and the width of the band.
enum NoteLayout {
    struct Place: Equatable {
        /// True if the collapsed band does not show all of the match: it is on a later line, or behind the ellipsis.
        let hidden: Bool
        /// The middle of the match, from the top of the full text.
        let midY: CGFloat
    }

    static func place(of match: Range<String.Index>, in note: String, width: CGFloat, lines: Int) -> Place? {
        guard width > 0 else { return nil }
        let range = NSRange(match, in: note)
        let full = Layout(note, width: width)
        let glyphs = full.manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let rect = full.manager.boundingRect(forGlyphRange: glyphs, in: full.container)
        let short = Layout(note, width: width, lines: lines)
        return Place(hidden: NSMaxRange(range) > short.visibleEnd, midY: rect.midY)
    }

    static func height(of note: String, width: CGFloat) -> CGFloat {
        let layout = Layout(note, width: width)
        return layout.manager.usedRect(for: layout.container).height
    }

    private struct Layout {
        let storage: NSTextStorage
        let manager = NSLayoutManager()
        let container: NSTextContainer

        init(_ note: String, width: CGFloat, lines: Int = 0) {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 1
            style.lineBreakStrategy = .standard
            storage = NSTextStorage(string: note, attributes: [.font: NSFont.systemFont(ofSize: 13), .paragraphStyle: style])
            container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            container.maximumNumberOfLines = lines
            if lines > 0 { container.lineBreakMode = .byTruncatingTail }
            manager.addTextContainer(container)
            storage.addLayoutManager(manager)
            manager.ensureLayout(for: container)
        }

        /// The end of the characters that show, before the ellipsis of the last line.
        var visibleEnd: Int {
            let glyphs = manager.glyphRange(for: container)
            guard glyphs.length > 0 else { return 0 }
            let cut = manager.truncatedGlyphRange(inLineFragmentForGlyphAt: NSMaxRange(glyphs) - 1)
            if cut.location != NSNotFound { return manager.characterIndexForGlyph(at: cut.location) }
            return NSMaxRange(manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
        }
    }
}

/// The mark of a clip with a note in the list. It has the accent color when the search text is in the note.
struct NoteMark: View {
    let matched: Bool

    var body: some View {
        Image(systemName: "note.text")
            .font(.system(size: 9, weight: matched ? .bold : .regular))
            .foregroundStyle(matched ? Color.accentColor : Color.secondary)
            .accessibilityHidden(true)
    }
}
