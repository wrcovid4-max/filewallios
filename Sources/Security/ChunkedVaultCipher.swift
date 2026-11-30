import Foundation
import CryptoKit

/// Streaming AES-256-GCM container. Version 2 authenticates record order and an explicit
/// terminal record, so truncation, reordering, duplication, and splicing are rejected.
enum ChunkedVaultCipher {
    private static let legacyMagic = Data("FWIOS001".utf8)
    static let magic = Data("FWIOS002".utf8)
    static let chunkSize = 1_048_576
    private static let dataRecord: UInt8 = 1
    private static let finalRecord: UInt8 = 0

    /// Portable cloud-sync envelope: magic + per-file salt + authenticated records.
    static func encryptSync(source: URL, destination: URL, key: SymmetricKey, salt: Data) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard salt.count == 16 else { throw VaultCipherError.invalidFormat }
        guard FileManager.default.createFile(atPath: destination.path, contents: magic + salt) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try output.seekToEnd()
        var index: UInt64 = 0
        while let chunk = try input.read(upToCount: chunkSize), !chunk.isEmpty {
            try writeRecord(type: dataRecord, index: index, plaintext: chunk, key: key, to: output)
            index += 1
        }
        try writeRecord(type: finalRecord, index: index, plaintext: Data(), key: key, to: output)
        try output.synchronize()
    }

    static func decryptSync(source: URL, destination: URL, key: SymmetricKey) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let header = try input.read(upToCount: magic.count) ?? Data()
        let salt = try input.read(upToCount: 16) ?? Data()
        guard header == magic, salt.count == 16 else { throw VaultCipherError.invalidFormat }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var index: UInt64 = 0
        var sawFinal = false
        while !sawFinal {
            let typeData = try input.read(upToCount: 1) ?? Data()
            guard typeData.count == 1, let type = typeData.first else { throw VaultCipherError.invalidFormat }
            let lengthData = try input.read(upToCount: 4) ?? Data()
            guard lengthData.count == 4 else { throw VaultCipherError.invalidFormat }
            let count = lengthData.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            guard count >= 28, count <= UInt32(chunkSize + 64) else { throw VaultCipherError.invalidFormat }
            let encrypted = try input.read(upToCount: Int(count)) ?? Data()
            guard encrypted.count == Int(count), let box = try? AES.GCM.SealedBox(combined: encrypted) else {
                throw VaultCipherError.invalidFormat
            }
            let clear = try AES.GCM.open(box, using: key, authenticating: aad(type: type, index: index))
            switch type {
            case dataRecord:
                guard !clear.isEmpty else { throw VaultCipherError.invalidFormat }
                try output.write(contentsOf: clear)
                index += 1
            case finalRecord:
                guard clear.isEmpty else { throw VaultCipherError.invalidFormat }
                sawFinal = true
                let trailing = try input.read(upToCount: 1) ?? Data()
                guard trailing.isEmpty else { throw VaultCipherError.invalidFormat }
            default:
                throw VaultCipherError.invalidFormat
            }
        }
        try output.synchronize()
    }

    static func encrypt(source: URL, destination: URL, key: SymmetricKey) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: destination.path, contents: magic) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: destination.path)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try output.seekToEnd()

        var index: UInt64 = 0
        while let chunk = try input.read(upToCount: chunkSize), !chunk.isEmpty {
            try writeRecord(type: dataRecord, index: index, plaintext: chunk, key: key, to: output)
            index += 1
        }
        // Authenticated end marker makes a clean EOF distinguishable from a truncated file.
        try writeRecord(type: finalRecord, index: index, plaintext: Data(), key: key, to: output)
        try output.synchronize()
    }

    static func decrypt(source: URL, destination: URL, key: SymmetricKey) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let header = try input.read(upToCount: magic.count) ?? Data()
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: destination.path)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }

        if header == legacyMagic {
            try decryptLegacy(input: input, output: output, key: key)
            return
        }
        guard header == magic else { throw VaultCipherError.invalidFormat }

        var index: UInt64 = 0
        var sawFinal = false
        while true {
            let typeData = try input.read(upToCount: 1) ?? Data()
            guard typeData.count == 1, let type = typeData.first else {
                throw VaultCipherError.invalidFormat
            }
            let lengthData = try input.read(upToCount: 4) ?? Data()
            guard lengthData.count == 4 else { throw VaultCipherError.invalidFormat }
            let count = lengthData.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            guard count >= 28, count <= UInt32(chunkSize + 64) else { throw VaultCipherError.invalidFormat }
            let encrypted = try input.read(upToCount: Int(count)) ?? Data()
            guard encrypted.count == Int(count), let box = try? AES.GCM.SealedBox(combined: encrypted) else {
                throw VaultCipherError.invalidFormat
            }
            let clear = try AES.GCM.open(box, using: key, authenticating: aad(type: type, index: index))

            switch type {
            case dataRecord:
                guard !clear.isEmpty else { throw VaultCipherError.invalidFormat }
                try output.write(contentsOf: clear)
                index += 1
            case finalRecord:
                guard clear.isEmpty else { throw VaultCipherError.invalidFormat }
                sawFinal = true
                let trailing = try input.read(upToCount: 1) ?? Data()
                guard trailing.isEmpty else { throw VaultCipherError.invalidFormat }
            default:
                throw VaultCipherError.invalidFormat
            }
            if sawFinal { break }
        }
        try output.synchronize()
    }

    private static func writeRecord(type: UInt8, index: UInt64, plaintext: Data,
                                    key: SymmetricKey, to output: FileHandle) throws {
        let sealed = try AES.GCM.seal(plaintext, using: key, authenticating: aad(type: type, index: index))
        guard let combined = sealed.combined else { throw CocoaError(.fileWriteUnknown) }
        var length = UInt32(combined.count).bigEndian
        try output.write(contentsOf: Data([type]))
        try output.write(contentsOf: Data(bytes: &length, count: 4))
        try output.write(contentsOf: combined)
    }

    private static func aad(type: UInt8, index: UInt64) -> Data {
        var value = index.bigEndian
        return Data([type]) + Data(bytes: &value, count: MemoryLayout<UInt64>.size)
    }

    /// Reads the original FWIOS001 format so existing vaults remain accessible after upgrade.
    private static func decryptLegacy(input: FileHandle, output: FileHandle, key: SymmetricKey) throws {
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
            try output.write(contentsOf: AES.GCM.open(box, using: key))
        }
    }
}

enum VaultCipherError: Error { case invalidFormat }
