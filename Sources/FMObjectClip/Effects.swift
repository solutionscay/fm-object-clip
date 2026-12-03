import FMClipCore
import SwiftUI

/// The question before a delete (`AppModel.deleteRequest`): a standard confirmation dialog with "Delete" and
/// "Cancel". Escape always cancels.
/// - Entries: "Delete" is the default button, so Return deletes. Edit > Undo puts the entries back.
/// - A folder: "Cancel" is the default button, so Return does not delete. "Delete" is destructive (red).
/// The default Delete button has no destructive role: on macOS 26 a destructive button can not be the default
/// button, and then Return did nothing (the old bug "delete does not work after Cmd+A").
/// On macOS 14 and later the dialog has the standard "Don’t ask again" check box. The Settings page has the same
/// switch (General > Ask before delete).
struct DeleteConfirmation: ViewModifier {
    @EnvironmentObject var model: AppModel
    @State private var suppress = false

    func body(content: Content) -> some View {
        let request = model.deleteRequest
        content.confirmationDialog(
            request?.title ?? "",
            isPresented: Binding(get: { model.deleteRequest != nil }, set: { if !$0 { model.cancelDelete() } }),
            titleVisibility: .visible,
            presenting: request
        ) { request in
            if request.deleteIsDefault {
                Button("Delete") { model.confirmDelete(dontAskAgain: suppress) }
                    .keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) { model.cancelDelete() }
            } else {
                Button("Delete", role: .destructive) { model.confirmDelete(dontAskAgain: suppress) }
                // A dialog button has one key: Cancel takes Return here, so the key monitor of ContentView gives
                // Escape to Cancel.
                Button("Cancel", role: .cancel) { model.cancelDelete() }
                    .keyboardShortcut(.defaultAction)
            }
        } message: { request in
            Text(request.message(uncategorized: model.uncategorizedName))
        }
        .modifier(SuppressionToggle(isSuppressed: $suppress))
        .onChange(of: request) { now in
            if now != nil { suppress = false } else { DispatchQueue.main.async { model.focusList() } }
        }
    }
}

/// The "Don’t ask again" check box of a dialog (macOS 14 and later).
private struct SuppressionToggle: ViewModifier {
    @Binding var isSuppressed: Bool

    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.dialogSuppressionToggle(isSuppressed: $isSuppressed)
        } else {
            content
        }
    }
}

/// The archive button in the toolbar bounces once when an item goes to the archive (macOS 14 and later, not with
/// Reduce Motion).
struct ArchiveBounce: ViewModifier {
    let trigger: Int
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        if #available(macOS 14.0, *), !reduceMotion {
            content.symbolEffect(.bounce, value: trigger)
        } else {
            content
        }
    }
}

/// A light haptic tap on a Force Touch trackpad after a change of the list (macOS 14 and later).
struct ChangeFeedback: ViewModifier {
    let trigger: Int

    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.sensoryFeedback(.levelChange, trigger: trigger)
        } else {
            content
        }
    }
}
