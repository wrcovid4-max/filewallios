import Foundation
import LocalAuthentication
import Security
import CommonCrypto

@MainActor
@Observable
final class HiddenVaultSecurity {
    enum Verification { case success, wrong, lockedOut(Int64), notSet }
    private(set) var isUnlocked = false
    private(set) var isPinSet = false
    private(set) var failedAttempts: Int
    private(set) var lockoutUntil: Int64
    private let defaults = UserDefaults.standard
    private let service = "com.filewall.ios.hidden-vault"
    private let account = "pin-verifier"

    init() {
        failedAttempts = defaults.integer(forKey: "fw.hidden.failed")
        lockoutUntil = defaults.object(forKey: "fw.hidden.lockout") as? Int64 ?? 0
        isPinSet = readVerifier() != nil
    }

    var lockoutRemainingMs: Int64 {
        max(0, lockoutUntil - Int64(Date().timeIntervalSince1970 * 1000))
    }

    func lock() { isUnlocked = false }

    func setPIN(_ pin: String) throws {
        guard pin.count == 4, pin.allSatisfy(\.isNumber) else {
            throw NSError(domain: "FileWallPIN", code: 1, userInfo: [NSLocalizedDescriptionKey: "Choose a 4-digit numeric passcode."])
        }
        var salt = Data(count: 16)
        let randomStatus = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        guard randomStatus == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(randomStatus)) }
        let hash = try derive(pin, salt: salt)
        try saveVerifier(salt + hash)
        isPinSet = true
        failedAttempts = 0
        lockoutUntil = 0
        persistAttempts()
        isUnlocked = true
    }

    func verifyPIN(_ pin: String) -> Verification {
        guard isPinSet, let verifier = readVerifier(), verifier.count == 48 else { return .notSet }
        let remaining = lockoutRemainingMs
        if remaining > 0 { return .lockedOut(remaining) }
        let salt = verifier.prefix(16)
        let expected = verifier.suffix(32)
        guard let actual = try? derive(pin, salt: Data(salt)) else { return .wrong }
        var difference: UInt8 = 0
        for index in 0..<32 { difference |= actual[index] ^ expected[expected.index(expected.startIndex, offsetBy: index)] }
        if difference == 0 {
            failedAttempts = 0
            lockoutUntil = 0
            persistAttempts()
            isUnlocked = true
            return .success
        }
        failedAttempts += 1
        if failedAttempts >= 5 {
            let exponent = min(failedAttempts - 5, 4)
            let delay = min(Int64(30_000) << exponent, 300_000)
            lockoutUntil = Int64(Date().timeIntervalSince1970 * 1000) + delay
            persistAttempts()
            return .lockedOut(delay)
        }
        persistAttempts()
        return .wrong
    }

    func unlockWithBiometrics() async throws {
        let context = LAContext()
        context.localizedCancelTitle = "Use passcode"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            throw error ?? NSError(domain: "FileWallBiometrics", code: 1, userInfo: [NSLocalizedDescriptionKey: "Biometrics are unavailable on this device."])
        }
        let success = try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Unlock your FileWall hidden vault.")
        if success { isUnlocked = true }
    }

    private func derive(_ pin: String, salt: Data) throws -> Data {
        let password = Data(pin.utf8)
        var output = Data(count: 32)
        let status = output.withUnsafeMutableBytes { out in
            password.withUnsafeBytes { pass in
                salt.withUnsafeBytes { saltBytes in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pass.bindMemory(to: Int8.self).baseAddress,
                        password.count, saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 120_000,
                        out.bindMemory(to: UInt8.self).baseAddress, 32)
                }
            }
        }
        guard status == kCCSuccess else { throw NSError(domain: "FileWallPIN", code: Int(status)) }
        return output
    }

    private func readVerifier() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private func saveVerifier(_ data: Data) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let status = SecItemAdd(insert as CFDictionary, nil)
            guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        } else if update != errSecSuccess {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(update))
        }
    }

    private func persistAttempts() {
        defaults.set(failedAttempts, forKey: "fw.hidden.failed")
        defaults.set(lockoutUntil, forKey: "fw.hidden.lockout")
    }
}