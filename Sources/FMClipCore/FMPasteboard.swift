import AppKit
import UniformTypeIdentifiers

/// One FileMaker object on a pasteboard: its class, its data (UTF-8 XML), and optional entry metadata
/// supplied by the tool that wrote the pasteboard.
public struct FMObject: Equatable, Sendable {
    public let cls: FMClass
    public let data: Data
    public let name: String?
    public let folder: String?
    public let order: Int?

    public init(cls: FMClass, data: Data, name: String? = nil, folder: String? = nil, order: Int? = nil) {
        self.cls = cls
        self.data = data
        self.name = name
        self.folder = folder
        self.order = order
    }
}

/// Reads and writes the FileMaker classes on a pasteboard. Other contents (plain text and others) are ignored.
public enum FMPasteboard {
    /// The pasteboard class `FOPN`: the name of the entry (UTF-8 text). A tool that puts FileMaker objects on the
    /// clipboard can add it next to the FileMaker class. FileMaker Pro ignores it.
    public static let nameType = NSPasteboard.PasteboardType("CorePasteboardFlavorType 0x464F504E")

    /// The pasteboard class `FOPF`: the folder of the entry (UTF-8 text). FileMaker Pro ignores it.
    public static let folderType = NSPasteboard.PasteboardType("CorePasteboardFlavorType 0x464F5046")

    /// FOPO contains the optional one-based order as UTF-8 decimal digits.
    public static let orderType = NSPasteboard.PasteboardType("CorePasteboardFlavorType 0x464F504F")

    public static func parseOrder(_ text: String) -> Int? {
        let digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard digits.utf8.allSatisfy({ (48...57).contains($0) }), let number = Int(digits), number > 0 else { return nil }
        return number
    }

    /// AppKit can advertise the legacy flavor but return its bytes only under the dynamic UTI.
    private static func data(_ board: NSPasteboard, type: NSPasteboard.PasteboardType, code: String) -> Data? {
        if let bytes = board.data(forType: type), !bytes.isEmpty { return bytes }
        guard let types = board.types, types.contains(type) else { return nil }
        for candidate in types where candidate.rawValue.hasPrefix("dyn.") {
            guard let tags = UTType(candidate.rawValue)?.tags else { continue }
            guard tags[UTTagClass(rawValue: "com.apple.ostype")]?.contains(code) == true ||
                tags[UTTagClass(rawValue: "com.apple.nspboard-type")]?.contains(type.rawValue) == true else { continue }
            if let bytes = board.data(forType: candidate), !bytes.isEmpty { return bytes }
        }
        return nil
    }

    public static func readOrder(_ pasteboard: NSPasteboard = .general) -> Int? {
        guard let data = data(pasteboard, type: orderType, code: "FOPO"),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return parseOrder(text)
    }

    /// The FileMaker objects that are on the pasteboard now, with their optional name, folder and order.
    public static func read(_ pasteboard: NSPasteboard = .general) -> [FMObject] {
        let name = readName(pasteboard)
        let folder = readFolder(pasteboard)
        let order = readOrder(pasteboard)
        return FMClass.allCases.compactMap { cls in
            guard let data = data(pasteboard, type: cls.pasteboardType, code: cls.rawValue) else { return nil }
            return FMObject(cls: cls, data: data, name: name, folder: folder, order: order)
        }
    }

    /// The name on the pasteboard (class `FOPN`), or nil if there is no name (see `cleanLabel`).
    public static func readName(_ pasteboard: NSPasteboard = .general) -> String? {
        data(pasteboard, type: nameType, code: "FOPN").flatMap(cleanLabel)
    }

    /// The folder on the pasteboard (class `FOPF`), or nil if there is no folder (see `cleanLabel`).
    public static func readFolder(_ pasteboard: NSPasteboard = .general) -> String? {
        data(pasteboard, type: folderType, code: "FOPF").flatMap(cleanLabel)
    }

    /// The maximum length of a name or a folder from the clipboard, in characters.
    public static let maxLabelLength = 200

    /// The text of a `FOPN` or `FOPF` value, made safe to keep:
    /// - Data that is not valid UTF-8 gives nil.
    /// - Line breaks and tabs become spaces. The other control characters (C0, DEL and C1, for example NUL) go away.
    /// - The spaces at the two ends go away, and the text is cut to `maxLabelLength` characters.
    /// - An empty result gives nil, the same as no value.
    public static func cleanLabel(_ data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        var scalars = String.UnicodeScalarView()
        for u in text.unicodeScalars {
            if CharacterSet.newlines.contains(u) || u == "\t" {
                scalars.append(" ")
            } else if u.properties.generalCategory != .control {  // Cc: C0, DEL and C1
                scalars.append(u)
            }
        }
        guard let clean = HistoryStore.cleanName(String(scalars)) else { return nil }
        return HistoryStore.cleanName(String(clean.prefix(maxLabelLength)))
    }

    /// Puts the data on the pasteboard with the class. Returns the new change count, or nil if the pasteboard refused the data.
    @discardableResult
    public static func write(_ data: Data, as cls: FMClass, to pasteboard: NSPasteboard = .general) -> Int? {
        pasteboard.clearContents()
        guard pasteboard.setData(data, forType: cls.pasteboardType) else { return nil }
        return pasteboard.changeCount
    }
}
