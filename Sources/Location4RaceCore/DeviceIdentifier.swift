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
    public static let cyclingInterval: TimeInterval = 3
    public static let movingInterval: TimeInterval = 5
    public static let stationaryInterval: TimeInterval = 30

    public static func interval(
        speedMetersPerSecond: Double,
        displacementMeters: Double,
        secondsSinceMovement: TimeInterval
    ) -> TimeInterval {
        if speedMetersPerSecond >= 2 {
            return cyclingInterval
        }
        if speedMetersPerSecond >= 0.5 || displacementMeters >= 5 || secondsSinceMovement < 12 {
            return movingInterval
        }
        return stationaryInterval
    }
}
