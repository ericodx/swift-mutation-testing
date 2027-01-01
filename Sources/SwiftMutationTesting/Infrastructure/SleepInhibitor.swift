import Foundation

enum SleepInhibitor {

    static let reason = "swift-mutation-testing run"

    static func preventingIdleSleep<T>(
        reason: String = reason,
        _ body: () async throws -> T
    ) async rethrows -> T {
        let assertion = acquire(reason: reason)
        defer { release(assertion) }
        return try await body()
    }
}
