struct ExecutionDeps: Sendable {
    let launcher: any ProcessLaunching
    let cacheStore: CacheStore
    let reporter: any ProgressReporter
    let counter: MutationCounter
    let killerTestFileResolver: KillerTestFileResolver
    var targetedSuites: [String: TargetedSuite] = [:]
    var timings = PhaseTimings()
    var now: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
}
