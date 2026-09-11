import XCTest
@testable import Location4RaceCore

final class DeviceIdentifierTests: XCTestCase {
    func testIdentifierHasExpectedFormat() {
        let id = DeviceIdentifier.make(from: UUID(uuidString: "C0FFEE00-0000-4000-8000-000000000001")!)
        XCTAssertEqual(id, "L4R-C0FFEE00000040008000000000000001")
        XCTAssertTrue(DeviceIdentifier.isValid(id))
        XCTAssertFalse(DeviceIdentifier.isValid("L4R-short"))
    }

    func testCyclingReportsEveryThreeSeconds() {
        XCTAssertEqual(
            MotionReportingPolicy.interval(speedMetersPerSecond: 4, displacementMeters: 12, secondsSinceMovement: 0),
            3
        )
    }

    func testSlowMovementReportsEveryFiveSeconds() {
        XCTAssertEqual(
            MotionReportingPolicy.interval(speedMetersPerSecond: 0.8, displacementMeters: 3, secondsSinceMovement: 0),
            5
        )
    }

    func testStationaryReportsEveryThirtySeconds() {
        XCTAssertEqual(
            MotionReportingPolicy.interval(speedMetersPerSecond: 0, displacementMeters: 0, secondsSinceMovement: 60),
            30
        )
    }
}
