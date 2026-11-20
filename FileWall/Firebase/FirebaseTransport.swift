import Foundation

enum SyncError: LocalizedError {
    case notConfigured, notSignedIn, badResponse
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Cloud sync isn't configured."
        case .notSignedIn: return "Sign in with Google first."
        case .badResponse: return "Unexpected response from Firebase."
        case .http(let code, let msg): return "Firebase error \(code): \(msg)"
        }
    }
}

/// Firebase Auth + Cloud Firestore + Firebase Storage over plain REST.
///
/// FileWall iOS takes no third-party dependencies, so instead of the Firebase SDK this
/// speaks the public REST APIs. The Google ID token from the existing native OAuth flow
/// is exchanged for a Firebase session (`accounts:signInWithIdp`) — the same Google
/// account therefore resolves to the SAME Firebase `uid` the Android app uses, which is
/// the key to `users/{uid}/…`.
///
/// Every write is a PATCH with an `updateMask` on a deterministic document id (an upsert,
/// never a create-with-random-id), so it can't duplicate.
actor FirebaseTransport {

    private var idToken: String?
    private(set) var uid: String?

    // MARK: Auth

    func signIn(googleIDToken: String) async throws -> String {
        guard FirebaseConfig.isConfigured else { throw SyncError.notConfigured }
        var comps = URLComponents(string: "https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp")!
        comps.queryItems = [URLQueryItem(name: "key", value: FirebaseConfig.apiKey)]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "postBody": "id_token=\(googleIDToken)&providerId=google.com",
            "requestUri": "http://localhost",
            "returnIdpCredential": true,
            "returnSecureToken": true
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data = try await send(req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = json["idToken"] as? String,
              let localId = json["localId"] as? String else { throw SyncError.badResponse }
        idToken = token
        uid = localId
        return localId
    }

    func signOut() { idToken = nil; uid = nil }

    // MARK: Firestore

    private var documentsRoot: String {
        "https://firestore.googleapis.com/v1/projects/\(FirebaseConfig.projectID)/databases/(default)/documents"
    }

    func listDocuments(collection: String) async throws -> [[String: Any?]] {
        var out: [[String: Any?]] = []
        var pageToken: String?
        repeat {
            var comps = URLComponents(string: "\(documentsRoot)/\(collection)")!
            var items = [URLQueryItem(name: "pageSize", value: "300")]
            if let pageToken { items.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            comps.queryItems = items
            var req = URLRequest(url: comps.url!)
            try authorize(&req, scheme: "Bearer")
            let data = try await send(req)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw SyncError.badResponse
            }
            for doc in (json["documents"] as? [[String: Any]]) ?? [] {
                out.append(FirestoreCodec.decode(fields: doc["fields"] as? [String: Any] ?? [:]))
            }
            pageToken = json["nextPageToken"] as? String
        } while pageToken != nil
        return out
    }

    func getDocument(path: String) async throws -> [String: Any?]? {
        var req = URLRequest(url: URL(string: "\(documentsRoot)/\(path)")!)
        try authorize(&req, scheme: "Bearer")
        do {
            let data = try await send(req)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return FirestoreCodec.decode(fields: json["fields"] as? [String: Any] ?? [:])
        } catch SyncError.http(404, _) {
            return nil
        }
    }

    /// Upsert: only the listed fields are written (merge semantics), the document is created if absent.
    func patchDocument(path: String, fields: [String: Any?]) async throws {
        var comps = URLComponents(string: "\(documentsRoot)/\(path)")!
        comps.queryItems = fields.keys.sorted().map { URLQueryItem(name: "updateMask.fieldPaths", value: $0) }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "PATCH"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        try authorize(&req, scheme: "Bearer")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["fields": FirestoreCodec.encode(fields: fields)])
        _ = try await send(req)
    }

    // MARK: Storage

    private func objectURL(_ path: String, media: Bool) -> URL {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
        let base = "https://firebasestorage.googleapis.com/v0/b/\(FirebaseConfig.storageBucket)/o/\(encoded)"
        return URL(string: media ? base + "?alt=media" : base)!
    }

    func upload(path: String, bytes: Data) async throws {
        var req = URLRequest(url: objectURL(path, media: false))
        req.httpMethod = "POST"
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        try authorize(&req, scheme: "Firebase")
        let (data, response) = try await URLSession.shared.upload(for: req, from: bytes)
        try check(data, response)
    }

    /// Returns nil when the object doesn't exist (yet).
    func download(path: String) async throws -> Data? {
        var req = URLRequest(url: objectURL(path, media: true))
        try authorize(&req, scheme: "Firebase")
        do { return try await send(req) } catch SyncError.http(404, _) { return nil }
    }

    // MARK: Plumbing

    private func authorize(_ req: inout URLRequest, scheme: String) throws {
        guard let idToken else { throw SyncError.notSignedIn }
        req.setValue("\(scheme) \(idToken)", forHTTPHeaderField: "Authorization")
    }

    private func send(_ req: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: req)
        try check(data, response)
        return data
    }

    private func check(_ data: Data, _ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw SyncError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw SyncError.http(http.statusCode, msg)
        }
    }
}

/// Firestore's typed-value JSON <-> plain Swift values.
enum FirestoreCodec {
    static func encode(fields: [String: Any?]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (k, v) in fields { out[k] = encode(v) }
        return out
    }

    private static func encode(_ value: Any?) -> [String: Any] {
        guard let value else { return ["nullValue": NSNull()] }
        switch value {
        case let v as Bool: return ["booleanValue": v]
        case let v as Int64: return ["integerValue": String(v)]
        case let v as Int: return ["integerValue": String(v)]
        case let v as Double: return ["doubleValue": v]
        case let v as String: return ["stringValue": v]
        default: return ["nullValue": NSNull()]
        }
    }

    static func decode(fields: [String: Any]) -> [String: Any?] {
        var out: [String: Any?] = [:]
        for (k, raw) in fields {
            guard let typed = raw as? [String: Any] else { continue }
            if let s = typed["stringValue"] as? String { out[k] = s }
            else if let i = typed["integerValue"] as? String { out[k] = Int64(i) ?? 0 }
            else if let i = typed["integerValue"] as? Int64 { out[k] = i }
            else if let d = typed["doubleValue"] as? Double { out[k] = Int64(d) }
            else if let b = typed["booleanValue"] as? Bool { out[k] = b }
            else { out[k] = nil }
        }
        return out
    }
}
