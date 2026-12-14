import Foundation

enum FTMS {
    struct Range: Equatable {
        let minimum: Int
        let maximum: Int
        let increment: Int

        init?(_ data: Data) {
            let bytes = Array(data)
            guard bytes.count == 6 else { return nil }
            minimum = Int(FTMS.signedWord(bytes, 0))
            maximum = Int(FTMS.signedWord(bytes, 2))
            increment = Int(FTMS.word(bytes, 4))
            guard maximum >= minimum, increment > 0 else { return nil }
        }

        func contains(_ value: Int) -> Bool {
            (minimum...maximum).contains(value) && (value - minimum).isMultiple(of: increment)
        }
    }

    enum Target: Equatable {
        case power(Int)
        case resistance(Int)
        case grade(Int)

        var command: [UInt8] {
            switch self {
            case .power(let watts):
                return [0x05] + FTMS.encode(watts)
            case .resistance(let tenths):
                return [0x04, UInt8(clamping: tenths)]
            case .grade(let hundredths):
                // Zero wind, Crr 0.0040, wind coefficient 0.51 kg/m.
                return [0x11, 0, 0] + FTMS.encode(hundredths) + [40, 51]
            }
        }

        var label: String {
            switch self {
            case .power(let watts): return "ERG · \(watts) W"
            case .resistance(let tenths): return String(format: "Resistance · %.1f", Double(tenths) / 10)
            case .grade(let hundredths): return String(format: "Slope · %.1f%%", Double(hundredths) / 100)
            }
        }
    }

    struct Telemetry {
        let speed: Double?
        let cadence: Double?
        let power: Int?

        init?(_ data: Data) {
            let bytes = Array(data)
            guard bytes.count >= 2 else { return nil }
            let flags = FTMS.word(bytes, 0)
            var cursor = 2
            func field(_ size: Int) -> Int {
                defer { cursor += size }
                return cursor
            }

            let speedOffset = flags & 1 == 0 ? field(2) : nil
            if flags & (1 << 1) != 0 { _ = field(2) }
            let cadenceOffset = flags & (1 << 2) != 0 ? field(2) : nil
            if flags & (1 << 3) != 0 { _ = field(2) }
            if flags & (1 << 4) != 0 { _ = field(3) }
            if flags & (1 << 5) != 0 { _ = field(2) }
            let powerOffset = flags & (1 << 6) != 0 ? field(2) : nil
            guard bytes.count >= cursor else { return nil }
            speed = speedOffset.map { Double(FTMS.word(bytes, $0)) / 100 }
            cadence = cadenceOffset.map { Double(FTMS.word(bytes, $0)) / 2 }
            power = powerOffset.map { Int(FTMS.signedWord(bytes, $0)) }
        }
    }

    static func reply(_ data: Data, for opcode: UInt8) -> UInt8? {
        let bytes = Array(data)
        guard bytes.count >= 3, bytes[0] == 0x80, bytes[1] == opcode else { return nil }
        return bytes[2]
    }

    static func word(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    private static func signedWord(_ bytes: [UInt8], _ offset: Int) -> Int16 {
        Int16(bitPattern: word(bytes, offset))
    }

    private static func encode(_ value: Int) -> [UInt8] {
        let bits = UInt16(bitPattern: Int16(clamping: value))
        return [UInt8(truncatingIfNeeded: bits), UInt8(bits >> 8)]
    }
}
