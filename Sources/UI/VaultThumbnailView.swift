import SwiftUI
import PDFKit
import AVFoundation
import CryptoKit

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
        .task(id: "\(item.id)-\(item.modifiedAt)-\(showDocPreviews)") {
            thumbnail = nil
            guard ["Images", "Videos", "PDFs"].contains(item.category) else { return }
            if item.category == "PDFs" && !showDocPreviews { return }

            let cachedURL = thumbnailCacheURL
            if let cached = UIImage(contentsOfFile: cachedURL.path) {
                thumbnail = cached
                return
            }

            let url: URL
            do { url = try vault.makePreview(item) }
            catch { return }
            defer { vault.removePreview(url) }

            let generated: UIImage?
            switch item.category {
            case "Images":
                generated = UIImage(contentsOfFile: url.path)
            case "PDFs":
                generated = PDFDocument(url: url)?.page(at: 0)?.thumbnail(
                    of: CGSize(width: 480, height: 320), for: .mediaBox
                )
            case "Videos":
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.appliesPreferredTrackTransform = true
                if let result = try? await generator.image(at: .zero) {
                    generated = UIImage(cgImage: result.image)
                } else {
                    generated = nil
                }
            default:
                generated = nil
            }

            guard let generated else { return }
            thumbnail = generated
            do {
                try FileManager.default.createDirectory(
                    at: cachedURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                guard let data = generated.jpegData(compressionQuality: 0.78) else { return }
                try data.write(to: cachedURL, options: .atomic)
                try FileManager.default.setAttributes(
                    [.protectionKey: FileProtectionType.complete],
                    ofItemAtPath: cachedURL.path
                )
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                var mutableURL = cachedURL
                try? mutableURL.setResourceValues(values)
            } catch {
                // A cache failure must never block opening the original vault item.
            }
        }
    }

    private var thumbnailCacheURL: URL {
        let digest = SHA256.hash(data: Data(item.id.utf8))
            .prefix(12)
            .map { String(format: "%02x", $0) }
            .joined()
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FileWallThumbnails", isDirectory: true)
        return directory.appendingPathComponent("\(digest)-\(item.modifiedAt).jpg")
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
