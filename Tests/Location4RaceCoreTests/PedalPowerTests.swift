import XCTest
@testable import Location4RaceCore

final class PedalPowerTests: XCTestCase {
    func testSideFromName() {
        XCTAssertEqual(PedalPower.side(ofName: "ASSIOMA12345L"), .left)
        XCTAssertEqual(PedalPower.side(ofName: "Assioma 12346r"), .right)
        XCTAssertEqual(PedalPower.side(ofName: "P1-L"), .left)
        XCTAssertNil(PedalPower.side(ofName: "GARMIN POWER"))
        XCTAssertNil(PedalPower.side(ofName: "4iiii"))
    }

    func testPartner() {
        let nearby = ["HRM-Pro", "ASSIOMA55555L", "ASSIOMA12346R", "P1-R"]
        XCTAssertEqual(PedalPower.partnerIndex(of: "ASSIOMA12345L", in: nearby), 2)
        XCTAssertEqual(PedalPower.partnerIndex(of: "ASSIOMA12346R", in: nearby), 1)
        XCTAssertNil(PedalPower.partnerIndex(of: "Stages 123", in: nearby))
    }

    func testTotal() {
        XCTAssertEqual(PedalPower.total([120, 130]), 250)
        XCTAssertEqual(PedalPower.total([120, nil]), 240) // un pedal sin datos: el otro cuenta doble
        XCTAssertEqual(PedalPower.total([250]), 250)
        XCTAssertNil(PedalPower.total([nil, nil]))
        XCTAssertNil(PedalPower.total([]))
    }

    func testBalance() {
        XCTAssertEqual(PedalPower.leftBalance(left: 120, right: 130), 48)
        XCTAssertNil(PedalPower.leftBalance(left: 0, right: 0))
        XCTAssertNil(PedalPower.leftBalance(left: 100, right: nil))
    }
}
