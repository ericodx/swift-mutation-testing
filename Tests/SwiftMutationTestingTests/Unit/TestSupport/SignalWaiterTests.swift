import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("SignalWaiter")
struct SignalWaiterTests {
    @Test("Given a waiter nothing resumes, when its limit passes, then the wait fails naming the signal")
    func anUnreleasedWaitFailsAtItsLimit() async {
        let waiter = SignalWaiter()

        let error = await #expect(throws: WaitExpired.self) {
            try await waiter.wait(for: "the first test", limit: .milliseconds(20))
        }

        #expect(error?.description == "waited 0.02 seconds for the first test and nothing released it")
    }

    @Test("Given a waiter resumed before it parks, when it waits, then it returns at once")
    func aResumedWaiterDoesNotWait() async throws {
        let waiter = SignalWaiter()
        waiter.resume()

        try await waiter.wait(for: "nothing", limit: .milliseconds(20))
    }

    @Test("Given a parked waiter, when its task is cancelled, then the wait ends with a cancellation")
    func aCancelledWaitThrowsCancellation() async {
        let waiter = SignalWaiter()
        let task = Task { try await waiter.wait(for: "a signal that never comes") }

        task.cancel()

        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("Given a waiter failed after being resumed, when it waits, then the first outcome wins")
    func theFirstOutcomeWins() async throws {
        let waiter = SignalWaiter()
        waiter.resume()
        waiter.fail(CancellationError())

        try await waiter.wait(for: "nothing", limit: .milliseconds(20))
    }
}
