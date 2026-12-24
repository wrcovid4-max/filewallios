import SwiftUI
import FoundationModels

/// Android parity: "Ask AI", answered on device. The model sees only names, types and sizes.
struct AskFilesSection: View {
    @Environment(VaultStore.self) private var vault
    @State private var question = ""
    @State private var answer = ""
    @State private var busy = false

    var body: some View {
        Section("Ask AI about your files") {
            TextField("Which files are largest?", text: $question).onSubmit { ask() }
            Button("Ask", systemImage: "sparkles") { ask() }.disabled(question.isEmpty || busy)
            if busy { ProgressView() }
            if !answer.isEmpty { Text(answer).textSelection(.enabled) }
        }
    }

    private func ask() {
        guard case .available = SystemLanguageModel.default.availability else {
            answer = "Apple Intelligence isn't available on this device."
            return
        }
        let files = vault.items.filter { !$0.hidden && $0.deletedAt == 0 }.sorted { $0.sizeBytes > $1.sizeBytes }
        let lines: [String] = files.prefix(60).map { "\($0.name) (\($0.category), \($0.sizeBytes) bytes)" }
        let prompt = "Files:\n" + lines.joined(separator: "\n") + "\n\nQuestion: " + question
        busy = true
        Task {
            do { answer = try await LanguageModelSession().respond(to: prompt).content }
            catch { answer = error.localizedDescription }
            busy = false
        }
    }
}
