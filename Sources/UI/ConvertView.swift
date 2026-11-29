import SwiftUI
import UniformTypeIdentifiers
import ZIPFoundation
import UIKit

struct ConvertView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss
    @State private var selectedURL: URL?
    @State private var selectedName: String?
    @State private var showingPicker = false
    @State private var working = false
    @State private var status: String?

    private let textExtensions: Set<String> = ["txt", "md", "csv", "log", "json", "xml", "html", "htm", "docx", "pptx"]

    private var fileExtension: String {
        selectedName.map { URL(fileURLWithPath: $0).pathExtension.lowercased() } ?? ""
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("On-device conversion") {
                    Text("Convert text, Word, PowerPoint and text-based files to Text or PDF. Conversion runs locally; results are saved in your encrypted vault.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        showingPicker = true
                    } label: {
                        Label(selectedName ?? "Choose a file", systemImage: "doc.badge.plus")
                    }
                    if let selectedName {
                        LabeledContent("Selected", value: selectedName)
                        if textExtensions.contains(fileExtension) {
                            if fileExtension != "txt" {
                                Button("Convert to Text (.txt)") { Task { await convert(to: .text) } }
                                    .disabled(working)
                            }
                            Button("Convert to PDF") { Task { await convert(to: .pdf) } }
                                .disabled(working)
                        } else {
                            Text("This file type is not supported yet. Supported: TXT, MD, CSV, LOG, JSON, XML, HTML, DOCX and PPTX.")
                                .font(.footnote).foregroundStyle(.red)
                        }
                    }
                }
                if working { ProgressView("Converting…") }
                if let status { Section { Text(status).font(.footnote) } }
            }
            .navigationTitle("Convert")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $showingPicker, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
                do {
                    selectedURL = try result.get().first
                    selectedName = selectedURL?.lastPathComponent
                    status = nil
                } catch { status = error.localizedDescription }
            }
        }
    }

    private enum Target { case text, pdf }

    @MainActor
    private func convert(to target: Target) async {
        guard let selectedURL, let selectedName else { return }
        let granted = selectedURL.startAccessingSecurityScopedResource()
        working = true
        defer {
            working = false
            if granted { selectedURL.stopAccessingSecurityScopedResource() }
        }
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("FileWallConvert-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: staging) }
            let text = try extractReadableText(from: selectedURL, extension: fileExtension, staging: staging)
            let base = URL(fileURLWithPath: selectedName).deletingPathExtension().lastPathComponent
            let outputName: String
            let outputURL: URL
            switch target {
            case .text:
                outputName = base + ".txt"
                outputURL = staging.appendingPathComponent(outputName)
                try text.write(to: outputURL, atomically: true, encoding: .utf8)
            case .pdf:
                outputName = base + ".pdf"
                outputURL = staging.appendingPathComponent(outputName)
                try makePDF(text: text).write(to: outputURL, options: [.atomic, .completeFileProtection])
            }
            try vault.importFile(outputURL)
            status = "Saved \(outputName) to your vault."
        } catch {
            status = "Could not convert this file: \(error.localizedDescription)"
        }
    }

    private func extractReadableText(from url: URL, extension ext: String, staging: URL) throws -> String {
        switch ext {
        case "docx":
            guard let archive = Archive(url: url, accessMode: .read), let entry = archive["word/document.xml"] else {
                throw conversionError("The Word document is missing its document content.")
            }
            let xmlURL = staging.appendingPathComponent("word.xml")
            _ = try archive.extract(entry, to: xmlURL)
            let xml = try String(contentsOf: xmlURL, encoding: .utf8)
            return cleanXML(xml, paragraphEnd: "</w:p>")
        case "pptx":
            guard let archive = Archive(url: url, accessMode: .read) else { throw conversionError("Could not open the PowerPoint file.") }
            let slides = archive.filter { $0.path.hasPrefix("ppt/slides/slide") && $0.path.hasSuffix(".xml") }
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            guard !slides.isEmpty else { throw conversionError("The presentation contains no readable slides.") }
            var output: [String] = []
            for (index, entry) in slides.enumerated() {
                let slideURL = staging.appendingPathComponent("slide-\(index).xml")
                _ = try archive.extract(entry, to: slideURL)
                let xml = try String(contentsOf: slideURL, encoding: .utf8)
                output.append(cleanXML(xml, paragraphEnd: "</a:p>"))
            }
            return output.joined(separator: "\n\n")
        case "html", "htm":
            let html = try String(contentsOf: url, encoding: .utf8)
            let noScripts = html.replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: " ", options: .regularExpression)
            return cleanXML(noScripts, paragraphEnd: "</p>")
        case "txt", "md", "csv", "log", "json", "xml":
            return try String(contentsOf: url, encoding: .utf8)
        default:
            throw conversionError("This file type is not supported.")
        }
    }

    private func cleanXML(_ xml: String, paragraphEnd: String) -> String {
        let withBreaks = xml.replacingOccurrences(of: paragraphEnd, with: "\n")
            .replacingOccurrences(of: "</w:tr>", with: "\n")
            .replacingOccurrences(of: "</a:br>", with: "\n")
        let stripped = withBreaks.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        return stripped.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func makePDF(text: String) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        let lines = text.components(separatedBy: .newlines)
            .flatMap { line in line.isEmpty ? [""] : stride(from: 0, to: line.count, by: 85).map { start in
                let begin = line.index(line.startIndex, offsetBy: start)
                let end = line.index(begin, offsetBy: min(85, line.distance(from: begin, to: line.endIndex)))
                return String(line[begin..<end])
            }}
        return renderer.pdfData { context in
            for chunk in stride(from: 0, to: max(lines.count, 1), by: 60) {
                context.beginPage()
                var y: CGFloat = 48
                for line in lines.dropFirst(chunk).prefix(60) {
                    (line as NSString).draw(at: CGPoint(x: 40, y: y), withAttributes: [
                        .font: UIFont.systemFont(ofSize: 11),
                        .foregroundColor: UIColor.darkText
                    ])
                    y += 13
                }
            }
        }
    }

    private func conversionError(_ message: String) -> NSError {
        NSError(domain: "FileWallConvert", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}