import SwiftUI
import PDFKit

/// Consent for Ask AI. Visible items remember the choice; hidden items are asked every time.
enum AIConsent {
    static let allFilesKey = "ai_allow_all_files"

    static func allowed(for item: VaultFileSnapshot) -> Bool {
        if item.isHidden { return false }
        let defaults = UserDefaults.standard
        return defaults.bool(forKey: allFilesKey) || defaults.bool(forKey: "ai_doc_\(item.id.uuidString)")
    }

    static func remember(for item: VaultFileSnapshot) {
        guard !item.isHidden else { return }
        UserDefaults.standard.set(true, forKey: "ai_doc_\(item.id.uuidString)")
    }

    static let vaultHistoryID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static var vaultAllowed: Bool {
        let defaults = UserDefaults.standard
        return defaults.bool(forKey: allFilesKey) || defaults.bool(forKey: "ai_doc_vault-summary")
    }
    static func rememberVault() {
        UserDefaults.standard.set(true, forKey: "ai_doc_vault-summary")
    }
}

/// Reads the text of a decrypted preview file (PDF or plain text).
enum DocText {
    static func read(url: URL) -> String {
        if url.pathExtension.lowercased() == "pdf", let doc = PDFDocument(url: url) {
            return (0..<doc.pageCount).map { index in
                "=== Page \(index + 1) ===\n" + (doc.page(at: index)?.string ?? "")
            }.joined(separator: "\n\n")
        }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
}

struct AskAISheet: View {
    let item: VaultFileSnapshot?
    let side: VaultSideSelector?
    private var isHidden: Bool { item?.isHidden ?? false }
    private var isVaultSummary: Bool { item.map { _ in false } ?? true }
    private var historyID: UUID { item?.id ?? AIConsent.vaultHistoryID }

    @Environment(\.dismiss) private var dismiss
    @State private var allowed = false
    @State private var context = ""
    @State private var suggestions: [String] = []
    @State private var turns: [GeminiClient.Turn] = []
    @State private var input = ""
    @State private var sending = false
    @State private var fileURL: URL?
    @State private var openPage: Int?
    @State private var chatID = UUID()
    @State private var showHistory = false
    @StateObject private var speech = SpeechInput()

    var body: some View {
        NavigationView {
            Group {
                if allowed { chat } else { consentCard }
            }
            .navigationTitle("Ask AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                if !isHidden {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }
                    }
                }
            }
        }
         .onAppear { allowed = item.map { AIConsent.allowed(for: $0) } ?? AIConsent.vaultAllowed }
        .onChange(of: speech.text) { input = $0 }
        .sheet(isPresented: $showHistory) {
            ChatHistoryList(itemID: historyID) { chat in
                chatID = chat.id
                turns = chat.turns.map { GeminiClient.Turn(fromUser: $0.fromUser, text: $0.text) }
                showHistory = false
            }
        }
        .task(id: allowed) { if allowed { await prepare() } }
        .sheet(isPresented: Binding(get: { openPage != nil }, set: { if !$0 { openPage = nil } })) {
            if let url = fileURL { PDFPageViewer(url: url, page: openPage ?? 1) }
        }
    }

    private var consentCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Send to Google Gemini?").font(.title3.bold())
            Text(isHidden
                 ? "This item is in the hidden vault, so you are asked every time. Nothing is remembered."
                 : isVaultSummary
                    ? "To answer, FileWall sends a list of your visible vault files to Google Gemini. Hidden files are never included."
                    : "To answer, FileWall sends the text it needs to Google Gemini. Choose Not now and nothing is sent. Your choice is remembered for this item.")
                .foregroundColor(.secondary)
            HStack {
                Button("Not now") { dismiss() }
                Spacer()
                Button("Allow") {
                    if let item { AIConsent.remember(for: item) }
                    else { AIConsent.rememberVault() }
                    allowed = true
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
    }

    private var chat: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if turns.isEmpty {
                        Text(isVaultSummary ? "Ask about your vault" : "Ask about this file").font(.headline)
                        Text("Tap a suggestion, or type your own question.")
                            .foregroundColor(.secondary)
                        ForEach(suggestions, id: \.self) { s in
                            Button(s) { send(s) }.buttonStyle(.bordered)
                        }
                    }
                    ForEach(Array(turns.enumerated()), id: \.offset) { _, turn in
                        HStack {
                            if turn.fromUser { Spacer() }
                            Text(turn.text)
                                .padding(10)
                                .background(turn.fromUser ? Color.accentColor : Color(.secondarySystemBackground))
                                .foregroundColor(turn.fromUser ? .white : .primary)
                                .cornerRadius(14)
                            if !turn.fromUser { Spacer() }
                        }
                    }
                    if !isVaultSummary, let page = lastPageMention, fileURL != nil, !sending {
                        Button("Open page \(page)") { openPage = page }
                            .buttonStyle(.borderedProminent)
                    }
                    if sending { ProgressView("Thinking…") }
                }
                .padding()
            }
            HStack {
                TextField("Type your question", text: $input, onCommit: { send(input) })
                    .textFieldStyle(.roundedBorder)
                Button { speech.toggle() } label: {
                    Image(systemName: speech.listening ? "mic.fill" : "mic")
                        .foregroundStyle(speech.listening ? Color.red : Color.accentColor)
                }
                Button { send(input) } label: { Image(systemName: "paperplane.fill") }
                    .disabled(sending || input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal)
            Text("This is an AI and can make mistakes. The model used here is Gemini by Google Inc.")
                .font(.caption2)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(8)
        }
    }

    /// The page the latest answer points to ("PAGE: N" at the end), if any.
    private var lastPageMention: Int? {
        guard let last = turns.last(where: { !$0.fromUser }),
              let range = last.text.range(of: "PAGE:\\s*\\d+", options: .regularExpression) else { return nil }
        return Int(last.text[range].filter(\.isNumber))
    }

    private func prepare() async {
        guard context.isEmpty else { return }
        var text = ""
        if let item, let side {
            if let url = try? await VaultService.shared.decryptToPreviewCache(id: item.id, name: item.name, side: side) {
                text = DocText.read(url: url)
                fileURL = url
            }
        } else if let store = try? await VaultService.shared.vaultStore(),
                  let files = try? await store.allFilesForBackup(sides: [.standard]) {
            text = files
                .filter { $0.deletedAt == nil && !$0.isHidden }
                .sorted { $0.dateAdded > $1.dateAdded }
                .prefix(300)
                .map { "\($0.name) | \($0.category.rawValue) | \($0.byteSize) bytes" }
                .joined(separator: "\n")
        }
        context = String(text.prefix(60000))
        if !context.isEmpty {
            suggestions = isVaultSummary
                ? ["How many files do I have?", "Which files are the largest?", "What did I save most recently?"]
                : ((try? await GeminiClient.suggestQuestions(context: context)) ?? [])
        }
    }

    private func send(_ raw: String) {
        let question = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !sending else { return }
        let history = turns
        turns.append(GeminiClient.Turn(fromUser: true, text: question))
        input = ""
        sending = true
        Task {
            let answer: String
            do {
                answer = try await GeminiClient.ask(question, context: context, history: Array(history.suffix(8)))
            } catch {
                answer = "Sorry, I couldn't get an answer right now. (\(error.localizedDescription))"
            }
            await MainActor.run {
                turns.append(GeminiClient.Turn(fromUser: false, text: answer))
                sending = false
                if !isHidden {
                    ChatHistoryStore.save(SavedChat(
                        id: chatID,
                        title: turns.first(where: { $0.fromUser })?.text ?? "Chat",
                        updated: Date(),
                        turns: turns.map { StoredTurn(fromUser: $0.fromUser, text: $0.text) }
                    ), for: historyID)
                }
            }
        }
    }
}
