import Foundation
import Synchronization

@testable import SwiftMutationTesting

final class DeadlineClock: Sendable {
    private let instant = Mutex(ContinuousClock.now)

    func now() -> ContinuousClock.Instant { instant.withLock { $0 } }
    func advance(_ seconds: Double) {
        instant.withLock { $0 = $0.advanced(by: .seconds(seconds)) }
    }
}

actor DeadlineGate {
    private var waiters: [SignalWaiter] = []
    private var open = false

    func wait() async throws {
        if !open { try await park(for: "the gate to open") }
    }

    func meetPair() async throws {
        guard !open else { return }
        if waiters.isEmpty {
            try await park(for: "a partner at the gate")
        } else {
            release()
        }
    }

    func release() {
        open = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }

    private func park(for signal: String) async throws {
        let waiter = SignalWaiter()
        waiters.append(waiter)
        try await waiter.wait(for: signal)
    }
}

extension ProcessRequest {
    var activeID: String { additionalEnvironment["__SWIFT_MUTATION_TESTING_ACTIVE"] ?? "" }
    var markerPath: String? { additionalEnvironment[ActivationMarker.environmentVariable] }
    var selectedTests: [String] {
        arguments.enumerated().filter { ["--filter", "-XCTest"].contains($1) }.map { arguments[$0.offset + 1] }
    }
}

actor DeadlineLauncher: ProcessLaunching {
    struct Reply: Sendable {
        var code: Int32 = 0
        var output = ""
        var activates = true
        var elapsed: Double = 0
    }

    typealias Script = @Sendable (ProcessRequest, Int) async throws -> Reply

    nonisolated let clock = DeadlineClock()
    private let script: Script
    private(set) var requests: [ProcessRequest] = []
    private var runningRetries = 0
    private(set) var peak = 0

    init(script: @escaping Script = { _, _ in Reply() }) {
        self.script = script
    }

    func launch(
        executableURL: URL, arguments: [String], workingDirectoryURL: URL, timeout: Double
    ) async throws -> Int32 {
        0
    }

    func launchCapturing(_ request: ProcessRequest) async throws -> (exitCode: Int32, output: String) {
        if request.activeID == DeadlineFixture.siblingID {
            request.recordActivation()
            return (0, "")
        }
        requests.append(request)
        let index = requests.filter { $0.activeID == request.activeID }.count
        if index == 2 { runningRetries += 1 }
        peak = max(peak, runningRetries)
        defer { if index == 2 { runningRetries -= 1 } }
        let reply = try await script(request, index)
        if reply.activates { request.recordActivation() }
        clock.advance(reply.elapsed)
        return (reply.code, reply.output)
    }
}

struct DeadlineFixture: Sendable {
    static let a = TestReference(library: .swiftTesting, id: "CoreTests.S/a()")
    static let b = TestReference(library: .swiftTesting, id: "CoreTests.S/b()")
    static let x = TestReference(library: .xctest, id: "CoreTests.X/testX")
    static let siblingID = "sibling"
    static let failure = "✘ Test \"a()\" failed after 0.001 seconds with 1 issue."

    let directory: URL
    let mutants: [MutantDescriptor]
    let sibling: MutantDescriptor?
    let launcher: DeadlineLauncher
    let reporter = MockProgressReporter()
    let stage: TestExecutionStage
    let journal: PlanJournal
    var context: TestExecutionContext

    init(
        count: Int = 1, workers: Int = 1, timeout: Double = 90,
        framework: TestingFramework = .swiftTesting, reproducing: Bool = false,
        alongside: Bool? = nil, launcher: DeadlineLauncher = DeadlineLauncher()
    ) async throws {
        let root = try FileHelpers.makeTemporaryDirectory()
        directory = root
        self.launcher = launcher
        mutants = (0 ..< count).map {
            makeMutantDescriptor(
                id: "m\($0)", utf8Offset: $0, isSchematizable: true, fingerprint: "f\($0)", functionBodyStart: $0
            )
        }
        sibling =
            alongside ?? (count == 1)
            ? makeMutantDescriptor(
                id: Self.siblingID, utf8Offset: count, isSchematizable: true, fingerprint: "fs",
                functionBodyStart: count
            ) : nil
        let all = mutants + (sibling.map { [$0] } ?? [])
        journal = PlanJournal(path: root.appendingPathComponent("plan.jsonl").path, mutants: all)
        let cache = CacheStore(storePath: root.appendingPathComponent("results.json").path, planJournal: journal)
        let pool = SimulatorPool(baseUDID: nil, size: workers, destination: "platform=macOS", launcher: launcher)
        try await pool.setUp()
        let deps = ExecutionDeps(
            launcher: launcher, cacheStore: cache, reporter: reporter, counter: MutationCounter(total: all.count),
            killerTestFileResolver: KillerTestFileResolver(testFilePaths: [], projectPath: root.path),
            now: launcher.clock.now
        )
        stage = TestExecutionStage(deps: deps, processorCount: 4)
        let bundle = TestBundle(url: root.appendingPathComponent("CoreTests.xctest"), libraries: [.swiftTesting])
        var coverage = TestCoverage()
        for mutant in all {
            if let key = TestCoverage.key(for: mutant) {
                coverage.sites[key] = [Self.a]
                coverage.measured.insert(key)
            }
        }
        var configuration = makeRunnerConfiguration(
            projectType: .spm, timeout: timeout, concurrency: workers, keepLogsPath: root.path
        )
        configuration.build.testingFramework = framework
        if reproducing { configuration.build.reproduction = Reproduction() }
        context = TestExecutionContext(
            artifact: BuildArtifact(derivedDataPath: root.path, xctestrunURL: nil, plist: nil),
            sandbox: Sandbox(rootURL: root), pool: pool,
            configuration: configuration,
            bundles: [bundle], coverage: coverage, baselineDurations: [bundle.url: [Self.a: 2]]
        )
    }

    mutating func useBothLibraries(separateBundles: Bool = false) {
        let core = context.bundles[0].url
        let other = separateBundles ? directory.appendingPathComponent("OtherTests.xctest") : core
        let x = separateBundles ? TestReference(library: .xctest, id: "OtherTests.X/testX") : Self.x
        if separateBundles {
            context.bundles.append(TestBundle(url: other, libraries: [.xctest]))
        } else {
            context.bundles[0].libraries.insert(.xctest)
        }
        context.baselineDurations[core] = [Self.a: 1, Self.b: 2]
        context.baselineDurations[other, default: [:]][x] = 2
        if let key = TestCoverage.key(for: mutants[0]) {
            context.coverage?.sites[key] = [Self.a, Self.b, x]
        }
    }

    var runnable: [MutantDescriptor] { mutants + (sibling.map { [$0] } ?? []) }

    func execute() async throws -> [ExecutionResult] {
        try await stage.execute(mutants: runnable, in: context).filter { $0.descriptor.id != Self.siblingID }
    }

    var entries: [PlanJournal.Entry] {
        JSONLines.read(PlanJournal.Entry.self, from: journal.path).filter { $0.fingerprint != "fs" }
    }
    func cleanUp() { FileHelpers.cleanup(directory) }
}
