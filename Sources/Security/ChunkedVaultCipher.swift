import Foundation
import CryptoKit

/// Streaming AES-256-GCM container. Each independently authenticated 1 MiB record
/// allows large media to be encrypted/decrypted without loading the whole file into RAM.
enum ChunkedVaultCipher {
    static let magic = Data("FWIOS001".utf8)
    static let chunkSize = 1_048_576

    static func encrypt(source: URL, destination: URL, key: SymmetricKey) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: destination.path, contents: magic) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destination.path)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try output.seekToEnd()
        while let chunk = try input.read(upToCount: chunkSize), !chunk.isEmpty {
            let sealed = try AES.GCM.seal(chunk, using: key)
            guard let combined = sealed.combined else { throw CocoaError(.fileWriteUnknown) }
            var length = UInt32(combined.count).bigEndian
            try output.write(contentsOf: Data(bytes: &length, count: 4))
            try output.write(contentsOf: combined)
        }
    }

    static func decrypt(source: URL, destination: URL, key: SymmetricKey) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let header = try input.read(upToCount: magic.count) ?? Data()
        guard header == magic else { throw VaultCipherError.invalidFormat }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destination.path)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        while true {
            let lengthData = try input.read(upToCount: 4) ?? Data()
            if lengthData.isEmpty { break }
            guard lengthData.count == 4 else { throw VaultCipherError.invalidFormat }
            let count = lengthData.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            guard count >= 28, count <= UInt32(chunkSize + 64) else { throw VaultCipherError.invalidFormat }
            let encrypted = try input.read(upToCount: Int(count)) ?? Data()
            guard encrypted.count == Int(count), let box = try? AES.GCM.SealedBox(combined: encrypted) else {
                throw VaultCipherError.invalidFormat
            }
            let clear = try AES.GCM.open(box, using: key)
            try output.write(contentsOf: clear)
        }
    }
}

enum VaultCipherError: Error { case invalidFormat }