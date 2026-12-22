import FMClipCore
import SwiftUI

/// The bar above the code of the selected entry: name, type, FileMaker file, folder and captured time.
struct ClipInfo: View {
    @EnvironmentObject var model: AppModel
    let entry: HistoryEntry

    private var tile: some View { TypeIcon(cls: entry.cls, tile: true) }
    private var name: some View {
        Text(entry.displayTitle).font(.system(size: 15, weight: .semibold))
            .lineLimit(1).fixedSize(horizontal: false, vertical: true)
    }
    private var type: some View {
        Text(model.typeLabel(entry)).fontWeight(.semibold).fixedSize()
    }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 12) {
                tile
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        name.onTapGesture(count: 2, perform: model.startRename)
                            .help("Double-click to edit info")
                        CopyNameButton(entry: entry)
                        Button { model.togglePins([entry]) } label: {
                            Image(systemName: entry.isPinned ? "pin.fill" : "pin")
                                .foregroundStyle(entry.isPinned ? Color.accentColor : Color.secondary)
                                .frame(width: 16, height: 16)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .help(entry.isPinned ? "Unpin (Shift-Cmd-P)" : "Pin (Shift-Cmd-P)")
                        .accessibilityLabel(entry.isPinned ? "Unpin" : "Pin")
                        Spacer(minLength: 0)
                        if model.isArchived(entry) {
                            Label("Archived", systemImage: "archivebox")
                                .fontWeight(.medium).foregroundStyle(.secondary).fixedSize()
                                .help(entry.isArchivedEntry ? "This entry is archived." : "The folder of this entry is archived.")
                        }
                        Toggle("Show XML", isOn: $model.showXML)
                            .toggleStyle(.switch).controlSize(.small).fixedSize()
                            .font(.system(size: 13)).padding(.leading, 6)
                    }.frame(height: 20)
                    HStack(spacing: geo.size.width < 640 ? 6 : 10) {
                        type
                        fields(width: geo.size.width)
                    }
                }
            }
            .padding(.leading, 12).padding(.trailing, 16)
            .frame(height: 64)
        }
        .frame(height: 64)
        .background {
            Color.clear.glassPanel(cornerRadius: 14)
        }
        .font(.system(size: 12))
    }

    @ViewBuilder private func fields(width: CGFloat) -> some View {
        let compact = width < 560
        field("doc", "File", entry.fmFile, compact: compact, editable: true)
        field("folder", "Folder", entry.folder ?? model.uncategorizedName, compact: compact)
        field("clock", "Captured", width < 720
              ? ContentView.shortTime(entry.time) : ContentView.displayTime(entry.time), compact: compact)
            .fixedSize()
    }

    private func fieldIcon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 14)
    }

    @ViewBuilder private func field(_ icon: String, _ label: String, _ value: String?,
                                    compact: Bool, editable: Bool = false) -> some View {
        Divider().frame(height: 12)
        HStack(spacing: 6) {
            fieldIcon(icon)
            if !compact { Text(label).foregroundStyle(.secondary).fixedSize() }
            let text = Text(value ?? "Unknown").italic(value == nil)
                .foregroundStyle(value == nil ? Color.secondary : Color.primary)
            if editable {
                Button(action: model.startRename) { text }.buttonStyle(.plain).help("Edit Info…")
            } else { text }
        }
        .frame(height: 16).lineLimit(1)
    }
}
