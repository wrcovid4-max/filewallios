import Foundation
import CryptoKit
import CommonCrypto
import Security

enum SyncCrypto {
    enum SyncError: LocalizedError {
        case malformedPayload, authenticationFailed, derivationFailed(Int32)
        var errorDescription: String? {
            switch self {
            case .malformedPayload: "The cloud file is incomplete."
            case .authenticationFailed: "The sync passphrase is incorrect or the cloud file is damaged."
            case .derivationFailed(let status): "Sync key derivation failed (\(status))."
            }
        }
    }

    /// Streams the portable FWIOS002 format; memory use is bounded to one 1 MiB chunk.
    static func encryptFile(source: URL, destination: URL, passphrase: String) throws {
        let salt = randomBytes(16)
        let key = try derive(passphrase, salt: salt)
        try ChunkedVaultCipher.encryptSync(
            source: source, destination: destination,
            key: SymmetricKey(data: key), salt: salt
        )
    }

    /// Reads new chunked blobs without buffering the file. Existing single-record blobs
    /// remain readable through the legacy Data-based decoder.
    static func decryptFile(source: URL, destination: URL, passphrase: String) throws {
        let handle = try FileHandle(forReadingFrom: source)
        let prefix = try handle.read(upToCount: 24) ?? Data()
        try? handle.close()
        if prefix.count == 24, prefix.prefix(8) == Data("FWIOS002".utf8) {
            let salt = prefix.suffix(16)
            let key = try derive(passphrase, salt: Data(salt))
            try ChunkedVaultCipher.decryptSync(source: source, destination: destination,
                                                key: SymmetricKey(data: key))
        } else {
            let payload = try Data(contentsOf: source)
            try decrypt(payload, passphrase: passphrase).write(to: destination, options: [.atomic])
        }
    }

    /// Android-compatible envelope: [salt 16][GCM nonce 12][ciphertext][GCM tag 16].
    static func encrypt(_ plaintext: Data, passphrase: String) throws -> Data {
        let salt = randomBytes(16)
        let nonceBytes = randomBytes(12)
        let keyData = try derive(passphrase, salt: salt)
        let nonce = try AES.GCM.Nonce(data: nonceBytes)
        let box = try AES.GCM.seal(plaintext, using: SymmetricKey(data: keyData), nonce: nonce)
        return salt + nonceBytes + box.ciphertext + box.tag
    }

    static func decrypt(_ payload: Data, passphrase: String) throws -> Data {
        guard payload.count >= 16 + 12 + 16 else { throw SyncError.malformedPayload }
        let salt = payload.subdata(in: 0..<16)
        let nonceData = payload.subdata(in: 16..<28)
        let body = payload.subdata(in: 28..<(payload.count - 16))
        let tag = payload.suffix(16)
        let keyData = try derive(passphrase, salt: salt)
        do {
            let nonce = try AES.GCM.Nonce(data: nonceData)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: body, tag: tag)
            return try AES.GCM.open(box, using: SymmetricKey(data: keyData))
        } catch {
            throw SyncError.authenticationFailed
        }
    }

    private static func derive(_ passphrase: String, salt: Data) throws -> Data {
        let password = Data(passphrase.utf8)
        var output = Data(count: 32)
        let status = output.withUnsafeMutableBytes { out in
            password.withUnsafeBytes { pass in
                salt.withUnsafeBytes { saltBytes in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pass.bindMemory(to: Int8.self).baseAddress,
                        password.count, saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 210_000,
                        out.bindMemory(to: UInt8.self).baseAddress, 32)
                }
            }
        }
        guard status == kCCSuccess else { throw SyncError.derivationFailed(status) }
        return output
    }

    private static func randomBytes(_ count: Int) -> Data {
        var bytes = Data(count: count)
        let status = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        precondition(status == errSecSuccess)
        return bytes
    }
}