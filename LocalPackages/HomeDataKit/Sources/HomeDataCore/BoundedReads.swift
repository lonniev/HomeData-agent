import Foundation

/// Reads that may never answer, because flaky accessories are everywhere in a
/// home, run under one deadline so that none of them can hold anything up
/// (SPEC.md, "Reads").
public enum BoundedReads {
    /// Starts every read at once and returns as soon as all have finished or
    /// the deadline passes, whichever comes first, with the time each
    /// successful read answered. A read that fails (returns `nil`) or is still
    /// running at the deadline is left out; a running one is cancelled and
    /// nothing waits for it.
    public static func run<ID: Hashable & Sendable>(
        _ ids: Set<ID>,
        deadline: Duration,
        read: @escaping @Sendable (ID) async -> Date?
    ) async -> [ID: Date] {
        guard !ids.isEmpty else { return [:] }
        let (events, sink) = AsyncStream.makeStream(of: ReadEvent<ID>.self)
        let reads = ids.map { id in Task { _ = sink.yield(.answered(id, await read(id))) } }
        let timer = Task {
            try? await Task.sleep(for: deadline)
            sink.yield(.deadline)
        }
        let tasks = reads + [timer]
        defer {
            tasks.forEach { $0.cancel() }
            sink.finish()
        }
        var answered: [ID: Date] = [:]
        var pending = ids.count
        for await event in events {
            switch event {
            case .answered(let id, let time):
                answered[id] = time
                pending -= 1
                if pending == 0 { return answered }
            case .deadline:
                return answered
            }
        }
        return answered
    }
}

private enum ReadEvent<ID: Sendable>: Sendable {
    case answered(ID, Date?)
    case deadline
}
