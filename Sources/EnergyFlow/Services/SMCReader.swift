import Foundation
import IOKit

/// Lightweight, read-only AppleSMC interface for reading live power telemetry keys
/// (e.g., `PSTR` system total power, `PDTR` power delivery input, `PU0R`–`PU5R` USB-C outgoing).
final class SMCReader {
    private struct SMCKeyDataVers {
        var major: UInt8 = 0
        var minor: UInt8 = 0
        var build: UInt8 = 0
        var reserved: UInt8 = 0
        var release: UInt16 = 0
    }

    private struct SMCKeyDataPLimitData {
        var version: UInt16 = 0
        var length: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
    }

    private struct SMCKeyDataKeyInfo {
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
        var pad0: UInt8 = 0
        var pad1: UInt8 = 0
        var pad2: UInt8 = 0
    }

    private typealias SMCBytes = (
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    )

    private struct SMCKeyData {
        var key: UInt32 = 0
        var vers = SMCKeyDataVers()
        var versPad: UInt16 = 0
        var pLimitData = SMCKeyDataPLimitData()
        var keyInfo = SMCKeyDataKeyInfo()
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var pad: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: SMCBytes = (
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0
        )
    }

    private struct CachedKeyInfo {
        let dataSize: UInt32
        let dataType: UInt32
    }

    private let kKernelIndexSMC: UInt32 = 2
    private let kSMCCmdReadBytes: UInt8 = 5
    private let kSMCCmdReadKeyInfo: UInt8 = 9

    private var connection: io_connect_t = 0
    private var isOpen = false
    /// Caches key metadata (and negative lookups as `nil`) to halve kernel calls per poll.
    private var keyInfoCache: [UInt32: CachedKeyInfo?] = [:]

    init() {
        open()
    }

    deinit {
        close()
    }

    private func open() {
        guard MemoryLayout<SMCKeyData>.size == 80 else { return }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }

        let result = IOServiceOpen(service, mach_task_self_, 0, &connection)
        if result == kIOReturnSuccess {
            isOpen = true
        }
    }

    private func close() {
        if isOpen && connection != 0 {
            IOServiceClose(connection)
            connection = 0
            isOpen = false
        }
    }

    /// Returns true if the given 4-character SMC key is supported by this Mac's SMC.
    func hasKey(_ key: String) -> Bool {
        guard isOpen, key.utf8.count == 4 else { return false }
        return resolveKeyInfo(for: Self.fourCharCode(key)) != nil
    }

    func readDouble(key: String) -> Double? {
        guard isOpen, key.utf8.count == 4 else { return nil }
        let fourCC = Self.fourCharCode(key)
        guard let info = resolveKeyInfo(for: fourCC) else { return nil }

        var input = SMCKeyData()
        var output = SMCKeyData()
        input.key = fourCC
        input.keyInfo.dataSize = info.dataSize
        input.data8 = kSMCCmdReadBytes

        guard callSMC(input: &input, output: &output), output.result == 0 else {
            return nil
        }

        let rawBytes = withUnsafeBytes(of: output.bytes) { Array($0.prefix(Int(info.dataSize))) }
        return Self.decode(bytes: rawBytes, dataType: info.dataType)
    }

    private func resolveKeyInfo(for fourCC: UInt32) -> CachedKeyInfo? {
        if let cached = keyInfoCache[fourCC] {
            return cached
        }

        var input = SMCKeyData()
        var output = SMCKeyData()
        input.key = fourCC
        input.data8 = kSMCCmdReadKeyInfo

        guard callSMC(input: &input, output: &output),
              output.result == 0,
              output.keyInfo.dataSize > 0,
              output.keyInfo.dataSize <= 32
        else {
            keyInfoCache[fourCC] = .some(nil)
            return nil
        }

        let info = CachedKeyInfo(
            dataSize: output.keyInfo.dataSize,
            dataType: output.keyInfo.dataType
        )
        keyInfoCache[fourCC] = info
        return info
    }

    private func callSMC(input: inout SMCKeyData, output: inout SMCKeyData) -> Bool {
        let inputSize = MemoryLayout<SMCKeyData>.stride
        var outputSize = MemoryLayout<SMCKeyData>.stride
        let kr = IOConnectCallStructMethod(
            connection,
            kKernelIndexSMC,
            &input,
            inputSize,
            &output,
            &outputSize
        )
        return kr == kIOReturnSuccess
    }

    private static func fourCharCode(_ string: String) -> UInt32 {
        var result: UInt32 = 0
        for byte in string.utf8.prefix(4) {
            result = (result << 8) | UInt32(byte)
        }
        return result
    }

    private static func fourCharString(_ code: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }

    private static func decode(bytes: [UInt8], dataType: UInt32) -> Double? {
        let typeStr = fourCharString(dataType)
        switch typeStr {
        case "flt ":
            guard bytes.count >= 4 else { return nil }
            // Apple Silicon stores `flt ` as little-endian IEEE 754 float
            let bits = UInt32(bytes[0])
                | (UInt32(bytes[1]) << 8)
                | (UInt32(bytes[2]) << 16)
                | (UInt32(bytes[3]) << 24)
            let value = Float(bitPattern: bits)
            return value.isFinite ? Double(value) : nil

        case "sp78":
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return Double(raw) / 256.0

        case "fpe2":
            guard bytes.count >= 2 else { return nil }
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(raw) / 4.0

        case "ui8 ":
            guard bytes.count >= 1 else { return nil }
            return Double(bytes[0])

        case "si8 ":
            guard bytes.count >= 1 else { return nil }
            return Double(Int8(bitPattern: bytes[0]))

        case "ui16":
            guard bytes.count >= 2 else { return nil }
            return Double((UInt16(bytes[0]) << 8) | UInt16(bytes[1]))

        case "si16":
            guard bytes.count >= 2 else { return nil }
            return Double(Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1])))

        case "ui32":
            guard bytes.count >= 4 else { return nil }
            let raw = (UInt32(bytes[0]) << 24)
                | (UInt32(bytes[1]) << 16)
                | (UInt32(bytes[2]) << 8)
                | UInt32(bytes[3])
            return Double(raw)

        default:
            return nil
        }
    }
}
