import Foundation
import IOKit

/// Reads chip temperatures from the SMC, the small controller that manages power,
/// fans and heat in every Mac.
///
/// Apple does not document it: the message layout below is the one the open
/// source community worked out. It needs no admin rights.
final class Sensors {
    private enum Command: UInt8 { case read = 5, keyAtIndex = 8, keyInfo = 9 }
    /// Byte positions inside the 80-byte message.
    private enum Offset { static let key = 0, size = 28, type = 32, result = 40, command = 42, index = 44, bytes = 48 }

    private var connection: io_connect_t = 0
    private var keys: [String] = []

    /// Not documented either, but these are the keys that climb under load.
    /// Tp: performance cores, Te: efficiency cores, Tg: graphics cores.
    static let cpu = ["Tp", "Te"], gpu = ["Tg"]

    init(_ prefixes: [String]) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return }
        keys = temperatureKeys(prefixes)
    }

    deinit { if connection != 0 { IOServiceClose(connection) } }

    /// Celsius, by sensor key.
    func temperatures() -> [(key: String, celsius: Double)] {
        keys.compactMap { key in
            guard let reply = call(.read, key: Self.code(key), size: 4) else { return nil }
            let celsius = Double(Float(bitPattern: Self.get(reply, Offset.bytes)))
            return (1..<130).contains(celsius) ? (key, celsius) : nil
        }
    }

    var hottest: Double? { temperatures().map(\.celsius).max() }

    private func temperatureKeys(_ prefixes: [String]) -> [String] {
        guard let reply = call(.read, key: Self.code("#KEY"), size: 4) else { return [] }
        let count = UInt32(bigEndian: Self.get(reply, Offset.bytes))
        return (0..<count).compactMap { index in
            guard let found = call(.keyAtIndex, index: index) else { return nil }
            let code: UInt32 = Self.get(found, Offset.key)
            let name = Self.name(code)
            guard prefixes.contains(where: name.hasPrefix), let info = call(.keyInfo, key: code),
                  Self.get(info, Offset.type) == Self.code("flt ") else { return nil }
            return name
        }
    }

    private func call(_ command: Command, key: UInt32 = 0, index: UInt32 = 0, size: UInt32 = 0) -> [UInt8]? {
        var input = [UInt8](repeating: 0, count: 80), output = input
        input.withUnsafeMutableBytes {
            $0.storeBytes(of: key, toByteOffset: Offset.key, as: UInt32.self)
            $0.storeBytes(of: size, toByteOffset: Offset.size, as: UInt32.self)
            $0.storeBytes(of: index, toByteOffset: Offset.index, as: UInt32.self)
            $0[Offset.command] = command.rawValue
        }
        var outputSize = output.count
        let handleEvent: UInt32 = 2
        guard IOConnectCallStructMethod(connection, handleEvent, input, input.count, &output, &outputSize) == KERN_SUCCESS,
              output[Offset.result] == 0 else { return nil }
        return output
    }

    private static func get(_ message: [UInt8], _ offset: Int) -> UInt32 {
        message.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
    }
    private static func code(_ name: String) -> UInt32 { name.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    private static func name(_ code: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
    }
}
