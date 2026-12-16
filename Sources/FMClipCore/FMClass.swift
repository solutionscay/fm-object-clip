import AppKit

/// The FileMaker Pro pasteboard classes that the app keeps.
public enum FMClass: String, CaseIterable, Codable, Sendable {
    case XMSS  // script steps
    case XMTB  // tables
    case XMFD  // fields
    case XML2  // layout objects
    case XMSC  // whole scripts

    /// "CorePasteboardFlavorType 0x" and the hex of the 4 ASCII letters, the type FileMaker Pro uses on macOS.
    public var pasteboardType: NSPasteboard.PasteboardType {
        let hex = rawValue.utf8.map { String(format: "%02X", $0) }.joined()
        return NSPasteboard.PasteboardType("CorePasteboardFlavorType 0x" + hex)
    }

    /// The name of the class in the window.
    public var label: String {
        switch self {
        case .XMSS: return "Script Steps"
        case .XMSC: return "Scripts"
        case .XMTB: return "Tables"
        case .XMFD: return "Fields"
        case .XML2: return "Layout"
        }
    }

    public var badgeLabel: String {
        switch self {
        case .XMSC: return "Script"
        case .XMSS: return "Steps"
        default: return label
        }
    }

    /// The objects of the class, for "Copy Script Steps" in the context menu of an entry.
    public var objectName: String {
        switch self {
        case .XMSC: return "Script"
        case .XML2: return "Layout Objects"
        default: return label
        }
    }
}
