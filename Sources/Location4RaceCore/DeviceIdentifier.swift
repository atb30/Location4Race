import Foundation

public enum DeviceIdentifier {
    public static func make(from uuid: UUID = UUID()) -> String {
        "L4R-" + uuid.uuidString.replacingOccurrences(of: "-", with: "").uppercased()
    }

    public static func isValid(_ value: String) -> Bool {
        let pattern = "^L4R-[0-9A-F]{32}$"
        return value.range(of: pattern, options: .regularExpression) != nil
    }
}

public enum MotionReportingPolicy {
    public static func isMoving(speed: Double, wasMoving: Bool) -> Bool {
        speed >= (wasMoving ? 0.4 : 0.8)
    }

    /// Seconds between reports. Short while moving so Track4Race can show the
    /// rider close to real time; longer when stopped to save battery and data.
    public static func interval(isMoving: Bool) -> TimeInterval {
        isMoving ? 2 : 10
    }
}
