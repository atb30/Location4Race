import XCTest
@testable import Location4RaceCore

final class ReportQueueTests: XCTestCase {
    func testNewestFirstAndCapacity() {
        var queue = ReportQueue<Int>(capacity: 3)
        [1, 2, 3, 4].forEach { queue.push($0) }
        XCTAssertEqual(queue.count, 3)
        XCTAssertEqual(queue.popNewest(), 4)
        XCTAssertEqual(queue.popNewest(), 3)
        XCTAssertEqual(queue.popNewest(), 2)
        XCTAssertNil(queue.popNewest())
    }

    func testRestoreKeepsOrderWithNewerReports() {
        var queue = ReportQueue<Int>(capacity: 10)
        [1, 2].forEach { queue.push($0) }
        let failed = queue.popNewest()!
        queue.push(5)
        queue.restore(failed, isOlder: <)
        XCTAssertEqual(queue.popNewest(), 5)
        XCTAssertEqual(queue.popNewest(), 2)
        XCTAssertEqual(queue.popNewest(), 1)
    }
}
