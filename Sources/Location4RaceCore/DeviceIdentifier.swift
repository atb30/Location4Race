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

    public static func interval(isMoving: Bool) -> TimeInterval {
        isMoving ? 5 : 10
    }
}
