struct RingBuffer<Element> {
    private var storage: [Element?]
    private var start = 0
    private(set) var count = 0

    init(capacity: Int) {
        precondition(capacity > 0)
        storage = Array(repeating: nil, count: capacity)
    }

    var capacity: Int { storage.count }

    subscript(index: Int) -> Element {
        precondition(index >= 0 && index < count)
        return storage[(start + index) % capacity]!
    }

    mutating func append(_ element: Element) {
        storage[(start + count) % capacity] = element
        if count == capacity {
            start = (start + 1) % capacity
        } else {
            count += 1
        }
    }

    mutating func removeAll() {
        for index in 0..<count {
            storage[(start + index) % capacity] = nil
        }
        start = 0
        count = 0
    }
}

extension RingBuffer: Sendable where Element: Sendable {}
