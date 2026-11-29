import Foundation
import AuthenticationServices
import CryptoKit
import Security
import UIKit

@MainActor
final class GoogleDriveBackup: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let tokenService = "com.filewall.ios.google"
    private let tokenAccount = "refresh-token"
    private(set) var googleIDToken: String?
    private var accessToken: String?
    private var accessTokenExpiry = Date.distantPast
    private var authSession: ASWebAuthenticationSession?
    private let session = URLSession(configuration: .default)

    var isConfigured: Bool {
        clientID != nil && reversedClientID != nil
    }
    var isSignedIn: Bool { readRefreshToken() != nil }
    private var clientID: String? {
        let value = Bundle.main.object(forInfoDictionaryKey: "GoogleOAuthClientID") as? String
        return value?.isEmpty == false && !value!.hasPrefix("$(") ? value : nil
    }
    private var reversedClientID: String? {
        let value = Bundle.main.object(forInfoDictionaryKey: "GoogleOAuthReversedClientID") as? String
        return value?.isEmpty == false && !value!.hasPrefix("$(") ? value : nil
    }

    func signIn() async throws -> String {
        guard let clientID, let reversedClientID else {
            throw driveError("Add the iOS OAuth client ID and reversed client ID to Info.plist. See IOS_GOOGLE_SETUP.md.")
        }
        let verifier = randomURLSafeString(count: 64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let state = randomURLSafeString(count: 24)
        let redirectURI = "\(reversedClientID):/oauth2redirect"
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "openid email https://www.googleapis.com/auth/drive.appdata"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent")
        ]
        guard let authURL = components.url else { throw driveError("Could not build Google sign-in URL.") }
        let callback = try await authenticate(url: authURL, callbackScheme: reversedClientID)
        guard let callbackComponents = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              let returnedState = callbackComponents.queryItems?.first(where: { $0.name == "state" })?.value,
              returnedState == state,
              let code = callbackComponents.queryItems?.first(where: { $0.name == "code" })?.value else {
            throw driveError("Google sign-in was cancelled or returned an invalid response.")
        }
        let token = try await exchangeCode(code, verifier: verifier, redirectURI: redirectURI, clientID: clientID)
        if let refresh = token.refreshToken { try saveRefreshToken(refresh) }
        googleIDToken = token.idToken
        accessToken = token.accessToken
        accessTokenExpiry = Date().addingTimeInterval(TimeInterval(token.expiresIn - 60))
        return try await accountEmail()
    }

    func firebaseAccessToken() async throws -> String { try await bearerToken() }

    func signOut() throws {
        accessToken = nil
        googleIDToken = nil
        accessTokenExpiry = .distantPast
        deleteRefreshToken()
    }

    func backup(vault: VaultStore) async throws {
        let passphrase = try await managedPassphrase()
        let archiveURL = FileManager.default.temporaryDirectory.appendingPathComponent("filewall-backup.fwvault")
        defer { try? FileManager.default.removeItem(at: archiveURL) }
        try await PortableArchiveService(vault: vault).exportArchive(to: archiveURL, passphrase: passphrase)
        try await upload(named: "filewall-backup.fwvault", file: archiveURL)
    }

    func restore(vault: VaultStore) async throws -> PortableArchiveService.RestoreResult {
        let passphrase = try await managedPassphrase()
        let archiveURL = FileManager.default.temporaryDirectory.appendingPathComponent("filewall-cloud-restore.fwvault")
        defer { try? FileManager.default.removeItem(at: archiveURL) }
        try await download(named: "filewall-backup.fwvault", to: archiveURL)
        return try await PortableArchiveService(vault: vault).restoreArchive(from: archiveURL, passphrase: passphrase)
    }

    func lastBackupAt() async throws -> String? {
        let token = try await bearerToken()
        let files = try await listFiles(token: token)
        return files.first(where: { $0.name == "filewall-backup.fwvault" })?.modifiedTime
    }

    private struct TokenResponse: Decodable {
        let accessToken: String
        let expiresIn: Int
        let refreshToken: String?
        let idToken: String?
        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token", expiresIn = "expires_in", refreshToken = "refresh_token", idToken = "id_token"
        }
    }

    private struct DriveFile: Decodable {
        let id: String
        let name: String
        let modifiedTime: String?
    }

    private struct DriveList: Decodable { let files: [DriveFile] }

    private func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callback, error in
                if let error { continuation.resume(throwing: error) }
                else if let callback { continuation.resume(returning: callback) }
                else { continuation.resume(throwing: self.driveError("Google sign-in did not return a callback.")) }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.authSession = session
            guard session.start() else {
                continuation.resume(throwing: driveError("Could not start Google sign-in."))
                return
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) ?? UIWindow()
    }

    private func exchangeCode(_ code: String, verifier: String, redirectURI: String, clientID: String) async throws -> TokenResponse {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formBody([
            "grant_type": "authorization_code", "code": code, "code_verifier": verifier,
            "client_id": clientID, "redirect_uri": redirectURI
        ])
        return try await decodeToken(request)
    }

    private func bearerToken() async throws -> String {
        if let accessToken, accessTokenExpiry > Date() { return accessToken }
        guard let refresh = readRefreshToken(), let clientID else {
            throw driveError("Sign in with Google to use cloud backup.")
        }
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formBody(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": clientID])
        let token = try await decodeToken(request)
        accessToken = token.accessToken
        accessTokenExpiry = Date().addingTimeInterval(TimeInterval(token.expiresIn - 60))
        return token.accessToken
    }

    private func decodeToken(_ request: URLRequest) async throws -> TokenResponse {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw driveError("Google token exchange failed: \(String(data: data, encoding: .utf8) ?? "unknown error")")
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    private func accountEmail() async throws -> String {
        let token = try await bearerToken()
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/oauth2/v3/userinfo")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await session.data(for: request)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return object?["email"] as? String ?? "Google account connected"
    }

    private func managedPassphrase() async throws -> String {
        let token = try await bearerToken()
        if let existing = try await findFile(named: "filewall-backup.key", token: token) {
            let data = try await downloadData(fileID: existing.id, token: token)
            guard let value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { throw driveError("The cloud backup key file is damaged.") }
            return value
        }
        var bytes = Data(count: 32)
        let status = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        guard status == errSecSuccess else { throw driveError("Could not generate cloud backup key.") }
        let value = bytes.base64EncodedString()
        try await upload(named: "filewall-backup.key", data: Data(value.utf8), token: token)
        return value
    }

    private func listFiles(token: String) async throws -> [DriveFile] {
        var components = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        components.queryItems = [
            URLQueryItem(name: "spaces", value: "appDataFolder"),
            URLQueryItem(name: "fields", value: "files(id,name,modifiedTime)"),
            URLQueryItem(name: "pageSize", value: "100")
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
        return try JSONDecoder().decode(DriveList.self, from: data).files
    }

    private func findFile(named name: String, token: String) async throws -> DriveFile? {
        try await listFiles(token: token).first(where: { $0.name == name })
    }

    private func download(named name: String, to destination: URL) async throws {
        let token = try await bearerToken()
        guard let file = try await findFile(named: name, token: token) else {
            throw driveError("No cloud backup exists for this Google account yet.")
        }
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/files/\(file.id)?alt=media")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (temporary, response) = try await session.download(for: request)
        try check(response, data: Data())
        if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
        try FileManager.default.copyItem(at: temporary, to: destination)
    }

    private func downloadData(fileID: String, token: String) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/files/\(fileID)?alt=media")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
        return data
    }

    private func upload(named name: String, file: URL) async throws {
        let token = try await bearerToken()
        let existing = try await findFile(named: name, token: token)
        let endpoint = existing.map {
            "https://www.googleapis.com/upload/drive/v3/files/\($0.id)?uploadType=media&fields=id"
        } ?? "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id"
        var request = URLRequest(url: URL(string: endpoint)!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if existing != nil {
            request.httpMethod = "PATCH"
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            let (data, response) = try await session.upload(for: request, fromFile: file)
            try check(response, data: data)
            return
        }

        let boundary = "FileWall-\(UUID().uuidString)"
        request.httpMethod = "POST"
        request.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let bodyURL = FileManager.default.temporaryDirectory.appendingPathComponent("fw-drive-upload-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: bodyURL) }
        FileManager.default.createFile(atPath: bodyURL.path, contents: nil)
        let output = try FileHandle(forWritingTo: bodyURL)
        defer { try? output.close() }
        let metadata = try JSONSerialization.data(withJSONObject: ["name": name, "parents": ["appDataFolder"]])
        try output.write(contentsOf: Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8))
        try output.write(contentsOf: metadata)
        try output.write(contentsOf: Data("\r\n--\(boundary)\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        while let chunk = try input.read(upToCount: 64 * 1024), !chunk.isEmpty {
            try output.write(contentsOf: chunk)
        }
        try output.write(contentsOf: Data("\r\n--\(boundary)--".utf8))
        try output.synchronize()
        let (data, response) = try await session.upload(for: request, fromFile: bodyURL)
        try check(response, data: data)
    }

    private func upload(named name: String, data: Data, token: String) async throws {
        let existing = try await findFile(named: name, token: token)
        let boundary = "FileWall-\(UUID().uuidString)"
        let metadata = try JSONSerialization.data(withJSONObject: ["name": name, "parents": existing == nil ? ["appDataFolder"] : []])
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8))
        body.append(metadata)
        body.append(Data("\r\n--\(boundary)\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--".utf8))

        let endpoint = existing.map {
            "https://www.googleapis.com/upload/drive/v3/files/\($0.id)?uploadType=media&fields=id"
        } ?? "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id"
        var request = URLRequest(url: URL(string: endpoint)!)
        if existing != nil {
            request.httpMethod = "PATCH"
            request.httpBody = data
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        } else {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (responseData, response) = try await session.data(for: request)
        try check(response, data: responseData)
    }

    private func check(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw driveError("Google Drive request failed: \(String(data: data, encoding: .utf8) ?? "unknown error")")
        }
    }

    private func readRefreshToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: tokenService,
            kSecAttrAccount as String: tokenAccount, kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func saveRefreshToken(_ token: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: tokenService,
            kSecAttrAccount as String: tokenAccount
        ]
        let data = Data(token.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let result = SecItemAdd(insert as CFDictionary, nil)
            guard result == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(result)) }
        } else if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    private func deleteRefreshToken() {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: tokenService,
            kSecAttrAccount as String: tokenAccount
        ] as CFDictionary)
    }

    private func randomURLSafeString(count: Int) -> String {
        var bytes = Data(count: count)
        _ = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        return bytes.base64URL
    }

    private func formBody(_ values: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(values.map { key, value in
            let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(key)=\(encoded)"
        }.joined(separator: "&").utf8)
    }

    private func driveError(_ message: String) -> NSError {
        NSError(domain: "FileWallGoogleDrive", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}