import XCTest
@testable import Location4RaceCore

final class DeviceIdentifierTests: XCTestCase {
    func testIdentifierHasExpectedFormat() {
        let id = DeviceIdentifier.make(from: UUID(uuidString: "C0FFEE00-0000-4000-8000-000000000001")!)
        XCTAssertEqual(id, "L4R-C0FFEE00000040008000000000000001")
        XCTAssertTrue(DeviceIdentifier.isValid(id))
        XCTAssertFalse(DeviceIdentifier.isValid("L4R-short"))
    }

    func testReportingIntervalsAndMovementThresholds() {
        XCTAssertEqual(MotionReportingPolicy.interval(isMoving: true), 2)
        XCTAssertEqual(MotionReportingPolicy.interval(isMoving: false), 10)
        XCTAssertTrue(MotionReportingPolicy.isMoving(speed: 1, wasMoving: false))
        XCTAssertTrue(MotionReportingPolicy.isMoving(speed: 0.5, wasMoving: true))
        XCTAssertFalse(MotionReportingPolicy.isMoving(speed: 0.5, wasMoving: false))
        XCTAssertFalse(MotionReportingPolicy.isMoving(speed: 0, wasMoving: true))
    }
}
