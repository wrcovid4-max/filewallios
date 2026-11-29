import SwiftUI
import QuickLook
import UIKit

struct FilePreviewSheet: View {
    @Environment(VaultStore.self) private var vault
    let item: VaultItem
    @State private var url: URL?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if let url {
                    QuickLookController(url: url)
                } else if let errorMessage {
                    ContentUnavailableView("Preview unavailable", systemImage: "doc.questionmark", description: Text(errorMessage))
                } else {
                    ProgressView("Preparing secure preview…")
                }
            }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if let url { ShareLink(item: url) { Image(systemName: "square.and.arrow.up") } }
                }
            }
        }
        .task {
            do { url = try vault.makePreview(item) }
            catch { errorMessage = error.localizedDescription }
        }
        .onDisappear {
            if let url { vault.removePreview(url) }
        }
    }
}

private struct QuickLookController: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}