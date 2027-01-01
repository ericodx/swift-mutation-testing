import Testing

@testable import SwiftMutationTesting

@Suite("CompositeProgressReporter")
struct CompositeProgressReporterTests {
    @Test("Given two reporters, when an event is reported, then both receive it, the first one first")
    func everyReporterReceivesEveryEvent() async {
        let first = MockProgressReporter()
        let second = MockProgressReporter()
        let composite = CompositeProgressReporter(reporters: [first, second])

        await composite.report(.buildStarted)
        await composite.report(.buildFinished(duration: 2))

        for reporter in [first, second] {
            let events = await reporter.events
            #expect(events.count == 2)
            guard case .buildStarted = events[0], case .buildFinished(let duration) = events[1] else {
                Issue.record("unexpected events \(events)")
                return
            }
            #expect(duration == 2)
        }
    }
}
