import SwiftUI
import QuickLook

struct PreviewItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct QuickLookView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let c = QLPreviewController()
        c.dataSource = context.coordinator
        return c
    }

    func updateUIViewController(_ c: QLPreviewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(_ url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController,
                               previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

struct FilePreview: View {
    let item: PreviewItem
    @Environment(\.dismiss) private var dismiss

    private var topBar: some View {
        HStack(spacing: 12) {
            Text(item.url.lastPathComponent)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer()
            Button("Done") { dismiss() }
                .font(.headline)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            QuickLookView(url: item.url)
        }
        .background(Color.black.ignoresSafeArea())
        .onDisappear {
            // delete the decrypted temp copy
            try? FileManager.default.removeItem(at: item.url.deletingLastPathComponent())
        }
    }
}
