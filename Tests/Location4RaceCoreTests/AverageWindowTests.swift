import XCTest
@testable import Location4RaceCore

final class AverageWindowTests: XCTestCase {
    func testAveragesAndResets() {
        var window = AverageWindow()
        XCTAssertNil(window.take())
        [200, 260, 0, 301].forEach { window.add($0) }
        XCTAssertEqual(window.take(), 190)
        XCTAssertTrue(window.isEmpty)
        XCTAssertNil(window.take())
        window.add(88)
        XCTAssertEqual(window.take(), 88)
    }

    func testQueueRestoresSavedElements() {
        let queue = ReportQueue<Int>(capacity: 3, elements: [1, 2, 3, 4, 5])
        XCTAssertEqual(queue.elements, [3, 4, 5])
        var copy = ReportQueue<Int>(capacity: 3, elements: queue.elements)
        XCTAssertEqual(copy.popNewest(), 5)
    }
}
