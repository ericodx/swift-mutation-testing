import Synchronization

struct WaitExpired: Error, CustomStringConvertible {
    let signal: String
    let limit: Duration

    var description: String { "waited \(limit) for \(signal) and nothing released it" }
}

final class SignalWaiter: Sendable {
    static let limit: Duration = .seconds(30)

    private enum State {
        case idle
        case parked(CheckedContinuation<Void, any Error>)
        case finished((any Error)?)
    }

    private let state = Mutex(State.idle)

    func resume() { finish(nil) }

    func fail(_ error: any Error) { finish(error) }

    func wait(for signal: String, limit: Duration = SignalWaiter.limit) async throws {
        let timer = Task {
            try await Task.sleep(for: limit)
            fail(WaitExpired(signal: signal, limit: limit))
        }
        defer { timer.cancel() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { park($0) }
        } onCancel: {
            fail(CancellationError())
        }
    }

    // MARK: - Private

    private func park(_ continuation: CheckedContinuation<Void, any Error>) {
        state.withLock { state in
            switch state {
            case .idle:
                state = .parked(continuation)
            case .finished(let error):
                Self.resume(continuation, with: error)
            case .parked:
                preconditionFailure("a SignalWaiter is waited on once")
            }
        }
    }

    private func finish(_ error: (any Error)?) {
        state.withLock { state in
            switch state {
            case .parked(let continuation):
                state = .finished(error)
                Self.resume(continuation, with: error)
            case .idle:
                state = .finished(error)
            case .finished:
                break
            }
        }
    }

    private static func resume(_ continuation: CheckedContinuation<Void, any Error>, with error: (any Error)?) {
        if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume()
        }
    }
}
