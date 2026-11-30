import Foundation

enum GeminiDocumentSuggestions {
    private static let models = ["gemini-3.8-flash", "gemini-3.6-flash"]

    static func generate(from documentText: String, apiKey: String) async throws -> [String] {
        let excerpt = String(documentText.prefix(60_000))
        guard !excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "FileWallGemini", code: 2, userInfo: [NSLocalizedDescriptionKey: "No readable text was found in this document."])
        }

        let prompt = "Read the document context and write exactly three short questions a reader would most likely ask about it. One question per line. No numbering and no other text.\n\nContext:\n" + excerpt
        let body: [String: Any] = [
            "system_instruction": [
                "parts": [["text": "You help the user understand their own files. Base questions only on the supplied document. Do not invent details."]]
            ],
            "contents": [
                ["role": "user", "parts": [["text": prompt]]]
            ]
        ]

        var lastRetryableError: Error?
        for (index, model) in models.enumerated() {
            do {
                let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!
                var request = URLRequest(url: url)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
                request.httpBody = try JSONSerialization.data(withJSONObject: body)

                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw NSError(domain: "FileWallGemini", code: -1,
                                  userInfo: [NSLocalizedDescriptionKey: "Gemini returned an invalid response."])
                }
                guard (200..<300).contains(http.statusCode) else {
                    let detail = String(data: data, encoding: .utf8) ?? "Unknown Gemini error"
                    let error = NSError(domain: "FileWallGemini", code: http.statusCode,
                                        userInfo: [NSLocalizedDescriptionKey: String(detail.prefix(240))])
                    // Only retry when the server explicitly says this model is unavailable
                    // or rate-limited. Never resend document text after auth, permission,
                    // malformed-request, transport, or unknown failures.
                    if index + 1 < models.count && (http.statusCode == 404 || http.statusCode == 429) {
                        lastRetryableError = error
                        continue
                    }
                    throw error
                }

                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                let candidates = json?["candidates"] as? [[String: Any]]
                let content = candidates?.first?["content"] as? [String: Any]
                let parts = content?["parts"] as? [[String: Any]]
                let answer = parts?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
                let questions = answer.split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: #"^\s*(?:\d+[.)]?|[-*])\s*"#, with: "", options: .regularExpression) }
                    .filter { !$0.isEmpty }
                    .prefix(3)
                guard questions.count == 3 else {
                    throw NSError(domain: "FileWallGemini", code: 3, userInfo: [NSLocalizedDescriptionKey: "Gemini did not return three usable questions."])
                }
                return Array(questions)
            } catch {
                // Network errors and local parsing errors are not safe reasons to send the
                // same private document to a second model endpoint.
                throw error
            }
        }
        throw lastRetryableError ?? NSError(domain: "FileWallGemini", code: 4)
    }
}
