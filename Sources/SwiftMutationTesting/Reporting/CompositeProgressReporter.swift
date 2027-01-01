struct CompositeProgressReporter: Sendable, ProgressReporter {
    let reporters: [any ProgressReporter]

    func report(_ event: RunnerEvent) async {
        for reporter in reporters {
            await reporter.report(event)
        }
    }
}
