import UIKit
import UniformTypeIdentifiers

/// Presents the system folder picker as a sheet inside SubWallet's own window.
/// (SwiftUI's file importer can open as a separate window on iPadOS 26, where the
/// location sidebar sometimes stays empty.)
enum FolderPicker {
    private static var activeDelegate: Delegate?

    static func present(onPick: @escaping (URL) -> Void) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first,
              var top = window.rootViewController else { return }
        while let next = top.presentedViewController { top = next }

        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.modalPresentationStyle = .formSheet
        let delegate = Delegate { url in
            activeDelegate = nil
            onPick(url)
        } cancelled: {
            activeDelegate = nil
        }
        activeDelegate = delegate
        picker.delegate = delegate
        top.present(picker, animated: true)
    }

    private final class Delegate: NSObject, UIDocumentPickerDelegate {
        let picked: (URL) -> Void
        let cancelled: () -> Void

        init(_ picked: @escaping (URL) -> Void, cancelled: @escaping () -> Void) {
            self.picked = picked
            self.cancelled = cancelled
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { picked(url) } else { cancelled() }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            cancelled()
        }
    }
}
