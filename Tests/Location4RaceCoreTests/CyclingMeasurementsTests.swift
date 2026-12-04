import XCTest
@testable import Location4RaceCore

final class CyclingMeasurementsTests: XCTestCase {
    func testHeartRateFormatsAndMissingContact() {
        XCTAssertEqual(CyclingMeasurements.heartRate([0, 150]), 150)
        XCTAssertEqual(CyclingMeasurements.heartRate([1, 44, 1]), 300)
        XCTAssertNil(CyclingMeasurements.heartRate([1, 44]))
        XCTAssertNil(CyclingMeasurements.heartRate([4, 150]))
    }

    func testCadenceWithWheelDataAndCounterRollover() throws {
        let before = try XCTUnwrap(CyclingMeasurements.cadenceEvent([2, 255, 255, 0, 254]))
        let after = try XCTUnwrap(CyclingMeasurements.cadenceEvent([3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2]))
        XCTAssertEqual(after.cadence(since: before), 60)
        XCTAssertNil(after.cadence(since: after))
        XCTAssertNil(CyclingMeasurements.cadenceEvent([1, 0, 0, 0, 0, 0, 0]))
    }

    func testSignedPowerAndOptionalFieldsBeforeCrankData() throws {
        let power = try XCTUnwrap(CyclingMeasurements.power([0x35, 0, 255, 255, 0, 0, 0, 0, 0, 0, 0, 0, 0, 10, 0, 0, 4]))
        XCTAssertEqual(power.watts, -1)
        XCTAssertEqual(power.crank, CyclingMeasurements.cadenceEvent([2, 10, 0, 0, 4]))
        XCTAssertNil(CyclingMeasurements.power([0, 0, 20]))
    }
}
