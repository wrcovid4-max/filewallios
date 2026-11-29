import Foundation
import CommonCrypto
import Security

enum PortableArchiveCipher {
    static let magic = Data("FWARCH01".utf8)
    static let iterations: UInt32 = 210_000
    private static let headerLength = 44
    private static let macLength = 32
    private static let bufferSize = 64 * 1024

    enum ArchiveError: LocalizedError {
        case invalidHeader, invalidIterations, wrongPassphraseOrDamaged, cryptoFailure(Int32)
        var errorDescription: String? {
            switch self {
            case .invalidHeader: "This is not a valid FileWall backup."
            case .invalidIterations: "The backup has an unsupported encryption header."
            case .wrongPassphraseOrDamaged: "Wrong passphrase or damaged backup."
            case .cryptoFailure(let status): "Archive cryptography failed (\(status))."
            }
        }
    }

    static func encrypt(zip: URL, to destination: URL, passphrase: String) throws {
        guard passphrase.utf8.count >= 8 else {
            throw NSError(domain: "FileWallArchive", code: 1, userInfo: [NSLocalizedDescriptionKey: "Passphrase must contain at least 8 UTF-8 bytes."])
        }
        let salt = randomData(count: 16)
        let iv = randomData(count: 16)
        let keys = try derive(passphrase: passphrase, salt: salt, rounds: iterations)
        var cryptor: CCCryptorRef?
        let createStatus = keys.aes.withUnsafeBytes { keyBytes in
            iv.withUnsafeBytes { ivBytes in
                CCCryptorCreateWithMode(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCMode(kCCModeCTR),
                    CCPadding(ccNoPadding), ivBytes.baseAddress, keyBytes.baseAddress, keys.aes.count,
                    nil, 0, 0, CCModeOptions(kCCModeOptionCTR_BE), &cryptor)
            }
        }
        guard createStatus == kCCSuccess, let cryptor else { throw ArchiveError.cryptoFailure(createStatus) }
        defer { CCCryptorRelease(cryptor) }

        if !FileManager.default.fileExists(atPath: destination.path) { FileManager.default.createFile(atPath: destination.path, contents: nil) }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try output.truncate(atOffset: 0)
        try output.write(contentsOf: magic)
        try output.write(contentsOf: salt)
        var rounds = iterations.bigEndian
        try output.write(contentsOf: Data(bytes: &rounds, count: 4))
        try output.write(contentsOf: iv)

        var mac = CCHmacContext()
        keys.mac.withUnsafeBytes { CCHmacInit(&mac, CCHmacAlgorithm(kCCHmacAlgSHA256), $0.baseAddress, keys.mac.count) }
        let input = try FileHandle(forReadingFrom: zip)
        defer { try? input.close() }
        while let chunk = try input.read(upToCount: bufferSize), !chunk.isEmpty {
            var encrypted = Data(count: chunk.count + kCCBlockSizeAES128)
            var moved = 0
            let encryptedCapacity = encrypted.count
            let status = chunk.withUnsafeBytes { src in
                encrypted.withUnsafeMutableBytes { dst in
                    CCCryptorUpdate(cryptor, src.baseAddress, chunk.count, dst.baseAddress, encryptedCapacity, &moved)
                }
            }
            guard status == kCCSuccess else { throw ArchiveError.cryptoFailure(status) }
            encrypted.count = moved
            encrypted.withUnsafeBytes { CCHmacUpdate(&mac, $0.baseAddress, encrypted.count) }
            try output.write(contentsOf: encrypted)
        }
        var final = Data(count: kCCBlockSizeAES128)
        var finalCount = 0
        let finalCapacity = final.count
        let finalStatus = final.withUnsafeMutableBytes { CCCryptorFinal(cryptor, $0.baseAddress, finalCapacity, &finalCount) }
        guard finalStatus == kCCSuccess else { throw ArchiveError.cryptoFailure(finalStatus) }
        if finalCount > 0 {
            final.count = finalCount
            final.withUnsafeBytes { CCHmacUpdate(&mac, $0.baseAddress, final.count) }
            try output.write(contentsOf: final)
        }
        var tag = Data(count: macLength)
        tag.withUnsafeMutableBytes { CCHmacFinal(&mac, $0.baseAddress) }
        try output.write(contentsOf: tag)
        try output.synchronize()
    }

    static func decrypt(source: URL, to zip: URL, passphrase: String) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let fileSize = try input.seekToEnd()
        guard fileSize >= UInt64(headerLength + macLength) else { throw ArchiveError.invalidHeader }
        try input.seek(toOffset: 0)
        let header = try input.read(upToCount: headerLength) ?? Data()
        guard header.count == headerLength, header.prefix(8) == magic else { throw ArchiveError.invalidHeader }
        let salt = header.subdata(in: 8..<24)
        let rounds = header.subdata(in: 24..<28).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard (1_000...2_000_000).contains(rounds) else { throw ArchiveError.invalidIterations }
        let iv = header.subdata(in: 28..<44)
        let cipherLength = fileSize - UInt64(headerLength + macLength)
        let keys = try derive(passphrase: passphrase, salt: salt, rounds: rounds)

        var cryptor: CCCryptorRef?
        let createStatus = keys.aes.withUnsafeBytes { keyBytes in
            iv.withUnsafeBytes { ivBytes in
                CCCryptorCreateWithMode(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCMode(kCCModeCTR),
                    CCPadding(ccNoPadding), ivBytes.baseAddress, keyBytes.baseAddress, keys.aes.count,
                    nil, 0, 0, CCModeOptions(kCCModeOptionCTR_BE), &cryptor)
            }
        }
        guard createStatus == kCCSuccess, let cryptor else { throw ArchiveError.cryptoFailure(createStatus) }
        defer { CCCryptorRelease(cryptor) }

        var mac = CCHmacContext()
        keys.mac.withUnsafeBytes { CCHmacInit(&mac, CCHmacAlgorithm(kCCHmacAlgSHA256), $0.baseAddress, keys.mac.count) }
        if !FileManager.default.fileExists(atPath: zip.path) { FileManager.default.createFile(atPath: zip.path, contents: nil) }
        let output = try FileHandle(forWritingTo: zip)
        defer { try? output.close() }
        try output.truncate(atOffset: 0)
        var remaining = cipherLength
        do {
            while remaining > 0 {
                let amount = Int(min(UInt64(bufferSize), remaining))
                guard let encrypted = try input.read(upToCount: amount), encrypted.count == amount else { throw ArchiveError.invalidHeader }
                remaining -= UInt64(amount)
                encrypted.withUnsafeBytes { CCHmacUpdate(&mac, $0.baseAddress, encrypted.count) }
                var clear = Data(count: encrypted.count + kCCBlockSizeAES128)
                var moved = 0
                let clearCapacity = clear.count
                let status = encrypted.withUnsafeBytes { src in
                    clear.withUnsafeMutableBytes { dst in
                        CCCryptorUpdate(cryptor, src.baseAddress, encrypted.count, dst.baseAddress, clearCapacity, &moved)
                    }
                }
                guard status == kCCSuccess else { throw ArchiveError.cryptoFailure(status) }
                clear.count = moved
                try output.write(contentsOf: clear)
            }
            var final = Data(count: kCCBlockSizeAES128)
            var finalCount = 0
            let finalCapacity = final.count
            let finalStatus = final.withUnsafeMutableBytes { CCCryptorFinal(cryptor, $0.baseAddress, finalCapacity, &finalCount) }
            guard finalStatus == kCCSuccess else { throw ArchiveError.cryptoFailure(finalStatus) }
            if finalCount > 0 { final.count = finalCount; try output.write(contentsOf: final) }
            let expected = try input.read(upToCount: macLength) ?? Data()
            guard expected.count == macLength else { throw ArchiveError.invalidHeader }
            var actual = Data(count: macLength)
            actual.withUnsafeMutableBytes { CCHmacFinal(&mac, $0.baseAddress) }
            var difference: UInt8 = 0
            for index in 0..<macLength { difference |= actual[index] ^ expected[index] }
            guard difference == 0 else { throw ArchiveError.wrongPassphraseOrDamaged }
            try output.synchronize()
        } catch {
            try? output.truncate(atOffset: 0)
            try? FileManager.default.removeItem(at: zip)
            throw error
        }
    }

    private static func derive(passphrase: String, salt: Data, rounds: UInt32) throws -> (aes: Data, mac: Data) {
        let password = Data(passphrase.utf8)
        var material = Data(count: 64)
        let status = material.withUnsafeMutableBytes { output in
            password.withUnsafeBytes { passwordBytes in
                salt.withUnsafeBytes { saltBytes in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), passwordBytes.bindMemory(to: Int8.self).baseAddress,
                        password.count, saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
                        output.bindMemory(to: UInt8.self).baseAddress, 64)
                }
            }
        }
        guard status == kCCSuccess else { throw ArchiveError.cryptoFailure(status) }
        return (material.subdata(in: 0..<32), material.subdata(in: 32..<64))
    }

    private static func randomData(count: Int) -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        precondition(status == errSecSuccess)
        return data
    }
}