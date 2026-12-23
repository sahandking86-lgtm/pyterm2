import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Finds the view controller currently on top, so we can present system pickers directly.
enum Presenter {
    static func top() -> UIViewController? {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              var vc = scene.keyWindow?.rootViewController else { return nil }
        while let p = vc.presentedViewController { vc = p }
        return vc
    }
}

/// Files / folder picker (opens files IN PLACE, so 10 GB files are streamed, never copied first).
final class DocPicker: NSObject, UIDocumentPickerDelegate {
    static let shared = DocPicker()
    private var completion: (([URL]) -> Void)?

    func present(types: [UTType], multiple: Bool, completion: @escaping ([URL]) -> Void) {
        guard let vc = Presenter.top() else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
        picker.allowsMultipleSelection = multiple
        picker.delegate = self
        self.completion = completion
        vc.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let c = completion
        completion = nil
        c?(urls)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        completion = nil
    }
}

/// Photos / videos picker (original quality, no re-encoding).
final class PhotoPicker: NSObject, PHPickerViewControllerDelegate {
    static let shared = PhotoPicker()
    private var completion: (([PHPickerResult]) -> Void)?

    func present(_ completion: @escaping ([PHPickerResult]) -> Void) {
        guard let vc = Presenter.top() else { return }
        var cfg = PHPickerConfiguration()
        cfg.selectionLimit = 0
        cfg.filter = PHPickerFilter.any(of: [PHPickerFilter.images, PHPickerFilter.videos])
        cfg.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: cfg)
        picker.delegate = self
        self.completion = completion
        vc.present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        let c = completion
        completion = nil
        if !results.isEmpty { c?(results) }
    }

    /// Copies one picked item into our temp folder (APFS clone, instant) so it can be encrypted from disk.
    static func load(_ r: PHPickerResult) async throws -> URL {
        let provider = r.itemProvider
        let ids = provider.registeredTypeIdentifiers
        let movie = ids.first { UTType($0)?.conforms(to: .movie) == true }
        let image = ids.first { UTType($0)?.conforms(to: .image) == true }
        let typeID: String = movie ?? image ?? ids.first ?? UTType.data.identifier
        let suggested = provider.suggestedName
        return try await withCheckedThrowingContinuation { cont in
            provider.loadFileRepresentation(forTypeIdentifier: typeID) { url, error in
                if let error { cont.resume(throwing: error); return }
                guard let url else {
                    cont.resume(throwing: VaultBackup.Failure(message: "Couldn't read that item."))
                    return
                }
                do {
                    let dir = FileManager.default.temporaryDirectory
                        .appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let base = suggested ?? url.deletingPathExtension().lastPathComponent
                    let ext = url.pathExtension
                    let name = ext.isEmpty ? base : base + "." + ext
                    let dest = dir.appendingPathComponent(name)
                    try FileManager.default.copyItem(at: url, to: dest)
                    cont.resume(returning: dest)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }
}
