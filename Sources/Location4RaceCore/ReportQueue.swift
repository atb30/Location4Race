import Foundation

/// Reports waiting to be sent to Traccar.
///
/// The newest report always goes first so the live map shows the current
/// position as soon as there is coverage again; older reports are sent
/// afterwards to fill in the history. Traccar keeps the newest fix as the
/// device's latest position even if older fixes arrive later.
public struct ReportQueue<Element> {
    public let capacity: Int
    private var items: [Element] = []

    public init(capacity: Int, elements: [Element] = []) {
        precondition(capacity > 0)
        self.capacity = capacity
        items = Array(elements.suffix(capacity))
    }

    /// Reports from oldest to newest, for saving the queue to disk.
    public var elements: [Element] { items }

    public var count: Int { items.count }
    public var isEmpty: Bool { items.isEmpty }

    /// Adds a report, dropping the oldest one when the queue is full.
    public mutating func push(_ element: Element) {
        items.append(element)
        if items.count > capacity { items.removeFirst(items.count - capacity) }
    }

    /// Removes and returns the newest report.
    public mutating func popNewest() -> Element? {
        items.popLast()
    }

    /// Puts back a report that could not be sent, keeping its age order
    /// relative to newer reports that arrived meanwhile.
    public mutating func restore(_ element: Element, isOlder: (Element, Element) -> Bool) {
        let index = items.firstIndex { !isOlder($0, element) } ?? items.endIndex
        items.insert(element, at: index)
        if items.count > capacity { items.removeFirst(items.count - capacity) }
    }

    public mutating func removeAll() { items.removeAll() }

    /// Newest and oldest reports still waiting.
    public var newest: Element? { items.last }
    public var oldest: Element? { items.first }

    /// Removes up to `limit` of the newest reports (newest first), to send them together.
    public mutating func popNewest(upTo limit: Int) -> [Element] {
        let count = min(max(0, limit), items.count)
        let chunk = Array(items.suffix(count).reversed())
        items.removeLast(count)
        return chunk
    }
}
