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

    private static let collapsedLines = 3
    /// The vertical padding of the band and the Show less button.
    private static let chrome: CGFloat = 16 + 18

    enum Measure { case full, collapsed, match }

    private func height(_ kind: Measure) -> CGFloat { heights[kind] ?? 0 }
    private var truncated: Bool { height(.full) > height(.collapsed) + 1 }
    private var expanded: Bool { opened ?? (height(.match) > height(.collapsed) + 1) }
    private var maxTextHeight: CGFloat { max(maxHeight - Self.chrome, height(.collapsed)) }

    var body: some View {
        let ranges = NoteText.matches(of: search, in: note)
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "note.text")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(width: 36, height: 17)
            VStack(alignment: .leading, spacing: 3) {
                noteText(NoteText.attributed(note, highlighting: ranges))
                    .background(alignment: .topLeading) { measures(firstMatch: ranges.first) }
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
        .background(Color.primary.opacity(scheme == .dark ? 0.065 : 0.045),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(count: 2, perform: model.startRename)
        .help("Double-click to edit info")
        .onPreferenceChange(HeightKey.self) { heights = $0 }
        // A new search can match a hidden line: open the note again, also after Show less.
        .onChange(of: search) { _ in if opened == false { opened = nil } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Note")
        .accessibilityValue(note)
        .accessibilityAction(named: "Edit Info…", model.startRename)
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
        .opacity(hover ? 1 : 0)
    }

    @ViewBuilder private func noteText(_ text: AttributedString) -> some View {
        if expanded && height(.full) > maxTextHeight {
            ScrollViewReader { proxy in
                ScrollView {
                    styled(Text(text))
                        .background(alignment: .top) {
                            // The bottom of the first match, to scroll to it.
                            Color.clear.frame(height: 1).id(Measure.match)
                                .padding(.top, max(height(.match) - 1, 0))
                        }
                }
                .onAppear { showMatch(proxy) }
                .onChange(of: height(.match)) { _ in showMatch(proxy) }
            }
            .frame(height: maxTextHeight)
        } else {
            styled(Text(text)).lineLimit(expanded ? nil : Self.collapsedLines)
        }
    }

    private func showMatch(_ proxy: ScrollViewProxy) {
        if opened == nil { proxy.scrollTo(Measure.match, anchor: .center) }
    }

    private func styled(_ text: Text) -> some View {
        text.font(.system(size: 13)).foregroundStyle(.primary).lineSpacing(1)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Invisible copies of the text at the same width. Their heights tell if 3 lines hide a part of the note, and if
    /// the first match is in that part.
    private func measures(firstMatch: Range<String.Index>?) -> some View {
        ZStack(alignment: .topLeading) {
            measure(.full, note)
            measure(.collapsed, note, lines: Self.collapsedLines)
            if let firstMatch { measure(.match, NoteText.prefix(of: note, through: firstMatch)) }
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

    static func attributed(_ note: String, highlighting ranges: [Range<String.Index>] = []) -> AttributedString {
        var result = AttributedString(note)
        let all = NSRange(note.startIndex..., in: note)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for match in detector?.matches(in: note, range: all) ?? [] {
            // Not file: or an app scheme: a note can come from another person, in a backup.
            guard let url = match.url, ["http", "https", "mailto"].contains(url.scheme?.lowercased()),
                  let range = Range(match.range, in: result) else { continue }
            result[range].link = url
            result[range].foregroundColor = .accentColor
            result[range].underlineStyle = .single
        }
        for match in ranges {
            guard let range = Range(NSRange(match, in: note), in: result) else { continue }
            result[range].backgroundColor = Color(nsColor: .systemYellow).opacity(0.5)
        }
        return result
    }

    /// The note up to the end of the word of the match. The added ellipsis wraps as the one that ends a cut line does.
    static func prefix(of note: String, through match: Range<String.Index>) -> String {
        let end = note[match.upperBound...].firstIndex(where: \.isWhitespace) ?? note.endIndex
        return note[..<end] + (end == note.endIndex ? "" : "…")
    }
}

/// The mark of a clip with a note in the list. It has the accent color when the search text is in the note.
struct NoteMark: View {
    let matched: Bool

    var body: some View {
        Image(systemName: "note.text")
            .font(.system(size: 9))
            .foregroundStyle(matched ? Color.accentColor : Color.secondary)
            .accessibilityHidden(true)
    }
}
