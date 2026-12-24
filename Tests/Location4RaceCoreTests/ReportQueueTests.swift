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

    func testPopNewestChunk() {
        var queue = ReportQueue<Int>(capacity: 10)
        [1, 2, 3, 4, 5].forEach { queue.push($0) }
        XCTAssertEqual(queue.newest, 5)
        XCTAssertEqual(queue.oldest, 1)
        XCTAssertEqual(queue.popNewest(upTo: 3), [5, 4, 3])
        XCTAssertEqual(queue.popNewest(upTo: 10), [2, 1])
        XCTAssertTrue(queue.isEmpty)
    }
}
