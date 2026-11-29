import SwiftUI
import QuickLook
import UIKit
import PDFKit

struct FilePreviewSheet: View {
    @Environment(VaultStore.self) private var vault
    let item: VaultItem
    @State private var url: URL?
    @State private var errorMessage: String?
    @State private var showingAIConsent = false
    @State private var showingAIResults = false
    @State private var aiQuestions: [String] = []
    @State private var aiMessage: String?
    @State private var isGeneratingAI = false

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
                if supportsAISuggestions {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { requestAISuggestions() } label: {
                            if isGeneratingAI { ProgressView() }
                            else { Image(systemName: "sparkles") }
                        }
                        .disabled(url == nil || isGeneratingAI || item.deletedAt > 0)
                        .accessibilityLabel("AI document suggestions")
                    }
                }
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
        .alert("Send document text to Gemini?", isPresented: $showingAIConsent) {
            Button("Allow once") { Task { await generateAISuggestions() } }
            Button("Allow for future documents") {
                if !item.hidden { UserDefaults.standard.set(true, forKey: "filewall.aiConsent") }
                Task { await generateAISuggestions() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The readable text from this document will be sent to Google Gemini to create three suggested questions. The file itself is not uploaded. Hidden-vault documents always require confirmation.")
        }
        .sheet(isPresented: $showingAIResults) {
            NavigationStack {
                List {
                    if let aiMessage {
                        ContentUnavailableView("AI suggestions unavailable", systemImage: "sparkles", description: Text(aiMessage))
                    } else {
                        ForEach(aiQuestions, id: \.self) { question in
                            Label(question, systemImage: "questionmark.circle")
                        }
                    }
                }
                .navigationTitle("AI Suggestions")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showingAIResults = false }
                    }
                }
            }
        }
    }

    private var supportsAISuggestions: Bool {
        ["pdf", "txt", "md", "csv", "log", "json", "xml", "html", "htm"].contains(item.fileExtension)
    }

    private func requestAISuggestions() {
        guard let key = GeminiAPIKeyStore.load(), !key.isEmpty else {
            aiMessage = "Add your Gemini API key in FileWall Settings first."
            aiQuestions = []
            showingAIResults = true
            return
        }
        if item.hidden || !UserDefaults.standard.bool(forKey: "filewall.aiConsent") {
            showingAIConsent = true
        } else {
            Task { await generateAISuggestions() }
        }
    }

    @MainActor
    private func generateAISuggestions() async {
        guard let url, let key = GeminiAPIKeyStore.load() else { return }
        isGeneratingAI = true
        aiMessage = nil
        aiQuestions = []
        defer { isGeneratingAI = false }
        do {
            let cacheKey = "filewall.ai.questions.\(item.id).\(item.modifiedAt)"
            if !item.hidden, let cached = UserDefaults.standard.stringArray(forKey: cacheKey), cached.count == 3 {
                aiQuestions = cached
            } else {
                let text = try extractReadableText(from: url)
                aiQuestions = try await GeminiDocumentSuggestions.generate(from: text, apiKey: key)
                if !item.hidden { UserDefaults.standard.set(aiQuestions, forKey: cacheKey) }
            }
        } catch {
            aiMessage = error.localizedDescription
        }
        showingAIResults = true
    }

    private func extractReadableText(from url: URL) throws -> String {
        if item.fileExtension == "pdf" || item.mimeType == "application/pdf" {
            guard let document = PDFDocument(url: url), let text = document.string else {
                throw NSError(domain: "FileWallAI", code: 1, userInfo: [NSLocalizedDescriptionKey: "No selectable text was found in this PDF."])
            }
            return text
        }
        let textExtensions: Set<String> = ["txt", "md", "csv", "log", "json", "xml", "html", "htm"]
        guard textExtensions.contains(item.fileExtension),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw NSError(domain: "FileWallAI", code: 2, userInfo: [NSLocalizedDescriptionKey: "AI suggestions currently support text files and text-based PDFs."])
        }
        return text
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