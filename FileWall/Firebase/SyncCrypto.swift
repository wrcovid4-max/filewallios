import Foundation
import CryptoKit
import CommonCrypto

/// "Tier A" portable encryption for cloud sync — byte-for-byte compatible with the
/// Android `SyncCrypto` (FIREBASE_BLUEPRINT.md §5).
///
/// Wire layout: `[salt 16B][iv 12B][ciphertext][16B GCM tag]`
/// KDF: PBKDF2-HMAC-SHA256, 210 000 iterations, 256-bit key, passphrase as UTF-8.
/// Firebase only ever sees this ciphertext.
enum SyncCrypto {

    enum CryptoError: Error { case truncated, kdfFailed, wrongPassphraseOrDamaged }

    private static let saltLength = 16
    private static let ivLength = 12
    private static let tagLength = 16
    private static let iterations: UInt32 = 210_000
    private static let keyBytes = 32
    private static let fingerprintSalt = Data(repeating: 0x46, count: 16)

    static func encrypt(_ plaintext: Data, passphrase: String) throws -> Data {
        var salt = Data(count: saltLength)
        let status = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, saltLength, $0.baseAddress!) }
        guard status == errSecSuccess else { throw CryptoError.kdfFailed }
        let key = try deriveKey(passphrase: passphrase, salt: salt)
        let sealed = try AES.GCM.seal(plaintext, using: key)          // random 12-byte nonce
        return salt + Data(sealed.nonce) + sealed.ciphertext + sealed.tag
    }

    static func decrypt(_ payload: Data, passphrase: String) throws -> Data {
        guard payload.count > saltLength + ivLength + tagLength else { throw CryptoError.truncated }
        let bytes = [UInt8](payload)
        let salt = Data(bytes[0..<saltLength])
        let iv = Data(bytes[saltLength..<(saltLength + ivLength)])
        let tagStart = bytes.count - tagLength
        let body = Data(bytes[(saltLength + ivLength)..<tagStart])
        let tag = Data(bytes[tagStart...])
        let key = try deriveKey(passphrase: passphrase, salt: salt)
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: iv), ciphertext: body, tag: tag)
            return try AES.GCM.open(box, using: key)
        } catch {
            throw CryptoError.wrongPassphraseOrDamaged
        }
    }

    /// Non-secret fingerprint of a passphrase (fixed salt) — matches Android's.
    static func fingerprint(passphrase: String) throws -> String {
        let key = try deriveKey(passphrase: passphrase, salt: fingerprintSalt)
        let hex = key.withUnsafeBytes { Data($0) }.map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(16))
    }

    static func sha256Tag(_ data: Data) -> String {
        "sha256:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func deriveKey(passphrase: String, salt: Data) throws -> SymmetricKey {
        let password = Array(passphrase.utf8)
        var derived = [UInt8](repeating: 0, count: keyBytes)
        let saltBytes = [UInt8](salt)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            password.map { Int8(bitPattern: $0) }, password.count,
            saltBytes, saltBytes.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            iterations,
            &derived, derived.count)
        guard status == kCCSuccess else { throw CryptoError.kdfFailed }
        return SymmetricKey(data: Data(derived))
    }
}
