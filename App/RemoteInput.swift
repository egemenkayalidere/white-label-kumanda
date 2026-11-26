enum RemoteInput: Equatable {
    case text(String)
    case key(String)
}

struct RemoteInputQueue {
    private var pending: [RemoteInput] = []
    var isEmpty: Bool { pending.isEmpty }
    var startsWithText: Bool {
        if case .text = pending.first { return true }
        return false
    }

    @discardableResult
    mutating func append(_ input: RemoteInput) -> Bool {
        if case .text(let added) = input, case .text(let prior) = pending.last,
           prior.utf8.count + added.utf8.count <= 32 {
            pending[pending.count - 1] = .text(prior + added)
            return true
        }
        guard pending.count < 32 else { return false }
        pending.append(input)
        return true
    }

    mutating func next() -> RemoteInput? {
        pending.isEmpty ? nil : pending.removeFirst()
    }

    mutating func removeAll() { pending.removeAll() }
}
