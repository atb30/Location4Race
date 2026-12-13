import Foundation

public enum CyclingMeasurements {
    public struct CrankEvent: Equatable {
        let revolutions: UInt16
        let ticks: UInt16

        public func cadence(since previous: Self) -> Int? {
            let elapsed = ticks &- previous.ticks
            guard elapsed > 0 else { return nil }
            let rpm = Double(revolutions &- previous.revolutions) * 61_440 / Double(elapsed)
            return rpm <= 250 ? Int(rpm.rounded()) : nil
        }
    }

    public static func heartRate(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= 2 else { return nil }
        let flags = bytes[0]
        if flags & 0x06 == 0x04 { return nil } // Contact supported but not detected.
        return flags & 1 == 0 ? Int(bytes[1]) : word(bytes, at: 1).map(Int.init)
    }

    public static func cadenceEvent(_ bytes: [UInt8]) -> CrankEvent? {
        guard let flags = bytes.first, flags & 2 != 0 else { return nil }
        return crank(bytes, at: flags & 1 == 0 ? 1 : 7)
    }

    public static func power(_ bytes: [UInt8]) -> (watts: Int, crank: CrankEvent?)? {
        guard let flags = word(bytes, at: 0), let rawPower = word(bytes, at: 2) else { return nil }
        var offset = 4
        if flags & 0x01 != 0 { offset += 1 } // Pedal power balance
        if flags & 0x04 != 0 { offset += 2 } // Accumulated torque
        if flags & 0x10 != 0 { offset += 6 } // Wheel revolution data
        return (Int(Int16(bitPattern: rawPower)), flags & 0x20 == 0 ? nil : crank(bytes, at: offset))
    }

    private static func crank(_ bytes: [UInt8], at offset: Int) -> CrankEvent? {
        guard let revolutions = word(bytes, at: offset), let ticks = word(bytes, at: offset + 2) else { return nil }
        return CrankEvent(revolutions: revolutions, ticks: ticks)
    }

    private static func word(_ bytes: [UInt8], at offset: Int) -> UInt16? {
        guard bytes.count >= offset + 2 else { return nil }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }
}
