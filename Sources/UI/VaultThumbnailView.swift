import SwiftUI
import PDFKit
import AVFoundation

struct VaultThumbnailView: View {
    @Environment(VaultStore.self) private var vault
    let item: VaultItem
    @State private var thumbnail: UIImage?
    @AppStorage("filewall.showDocPreviews") private var showDocPreviews = true

    var body: some View {
        Group {
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: placeholder)
                    .font(.system(size: 34))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.quaternary)
            }
        }
        .clipped()
        .task(id: "\(item.id)-\(showDocPreviews)") {
            guard ["Images", "Videos", "PDFs"].contains(item.category) else { return }
            if item.category == "PDFs" && !showDocPreviews { return }
            let url: URL
            do { url = try vault.makePreview(item) }
            catch { return }
            defer { vault.removePreview(url) }
            switch item.category {
            case "Images":
                thumbnail = UIImage(contentsOfFile: url.path)
            case "PDFs":
                thumbnail = PDFDocument(url: url)?.page(at: 0)?.thumbnail(
                    of: CGSize(width: 240, height: 160), for: .mediaBox
                )
            case "Videos":
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.appliesPreferredTrackTransform = true
                if let result = try? await generator.image(at: .zero) { thumbnail = UIImage(cgImage: result.image) }
            default: break
            }
        }
    }

    private var placeholder: String {
        switch item.category {
        case "Images": "photo"
        case "Videos": "video"
        case "Audio": "waveform"
        case "PDFs": "doc.richtext"
        default: "doc"
        }
    }
}