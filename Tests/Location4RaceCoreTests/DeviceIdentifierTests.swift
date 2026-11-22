import XCTest
@testable import Location4RaceCore

final class DeviceIdentifierTests: XCTestCase {
    func testIdentifierHasExpectedFormat() {
        let id = DeviceIdentifier.make(from: UUID(uuidString: "C0FFEE00-0000-4000-8000-000000000001")!)
        XCTAssertEqual(id, "L4R-C0FFEE00000040008000000000000001")
        XCTAssertTrue(DeviceIdentifier.isValid(id))
        XCTAssertFalse(DeviceIdentifier.isValid("L4R-short"))
    }

    func testReportsEveryTenSeconds() {
        XCTAssertEqual(MotionReportingPolicy.reportingInterval, 10)
    }
}
