import Foundation

@testable import SwiftMutationTesting

actor WarmSandboxLauncher: ProcessLaunching {
    private enum Signal {
        case everyBuildArrived
        case firstTestStarted
        case everySandboxStartedATest
        case otherSandboxesRan(Int)
    }

    private let sandboxes: Int
    private let failsWarmBuildsAfterTheFirstRoot: Bool
    private let failsEveryBuild: Bool
    private let warmBuildsEndTogether: Bool
    private let laterWarmBuildsWaitForTheFirstTest: Bool
    private let testRunsStartTogether: Bool
    private let firstSandboxHoldsUntilOthersRun: Int?
    private let waitLimit: Duration
    private var roots: [String] = []
    private var brokenRoots: Set<String> = []
    private var arrivedBuilds = 0
    private var inFlightBuilds = 0
    private var waiting: [(signal: Signal, waiter: SignalWaiter)] = []
    private(set) var maxInFlightBuilds = 0
    private(set) var testRunsByRoot: [String: Int] = [:]
    private(set) var firstTestStartedAt: Date?
    private(set) var warmBuildsFinishedAt: [Date] = []

    init(
        sandboxes: Int = 2,
        failsWarmBuildsAfterTheFirstRoot: Bool = false,
        failsEveryBuild: Bool = false,
        warmBuildsEndTogether: Bool = false,
        laterWarmBuildsWaitForTheFirstTest: Bool = false,
        testRunsStartTogether: Bool = false,
        firstSandboxHoldsUntilOthersRun: Int? = nil,
        waitLimit: Duration = SignalWaiter.limit
    ) {
        self.sandboxes = sandboxes
        self.failsWarmBuildsAfterTheFirstRoot = failsWarmBuildsAfterTheFirstRoot
        self.failsEveryBuild = failsEveryBuild
        self.warmBuildsEndTogether = warmBuildsEndTogether
        self.laterWarmBuildsWaitForTheFirstTest = laterWarmBuildsWaitForTheFirstTest
        self.testRunsStartTogether = testRunsStartTogether
        self.firstSandboxHoldsUntilOthersRun = firstSandboxHoldsUntilOthersRun
        self.waitLimit = waitLimit
    }

    var buildRoots: [String] { roots }

    func launch(
        executableURL: URL,
        arguments: [String],
        workingDirectoryURL: URL,
        timeout: Double
    ) async throws -> Int32 {
        0
    }

    func launchCapturing(
        _ request: ProcessRequest
    ) async throws -> (exitCode: Int32, output: String) {
        request.recordActivation()
        let root = request.workingDirectoryURL.path

        if request.arguments.first == "build" {
            return try await build(in: root)
        }

        if request.arguments.first == "test" || request.arguments.first == "xctest"
            || request.executableURL.lastPathComponent == "swiftpm-testing-helper"
        {
            try await test(in: root)
        }

        return (0, "")
    }

    // MARK: - Private

    private func build(in root: String) async throws -> (exitCode: Int32, output: String) {
        let isWarmBuild = !roots.contains(root)
        if isWarmBuild { roots.append(root) }

        if failsEveryBuild || (failsWarmBuildsAfterTheFirstRoot && isWarmBuild && roots.count > 1) {
            brokenRoots.insert(root)
        }

        inFlightBuilds += 1
        maxInFlightBuilds = max(maxInFlightBuilds, inFlightBuilds)
        arrivedBuilds += 1
        wake()
        if isWarmBuild {
            if warmBuildsEndTogether { try await wait(for: .everyBuildArrived) }
            if laterWarmBuildsWaitForTheFirstTest, roots.first != root { try await wait(for: .firstTestStarted) }
        }
        inFlightBuilds -= 1
        if isWarmBuild { warmBuildsFinishedAt.append(Date()) }

        return brokenRoots.contains(root) ? (1, "error: warm build broke in \(root)") : (0, "")
    }

    private func test(in root: String) async throws {
        if firstTestStartedAt == nil { firstTestStartedAt = Date() }
        testRunsByRoot[root, default: 0] += 1
        wake()
        if testRunsStartTogether { try await wait(for: .everySandboxStartedATest) }
        if let others = firstSandboxHoldsUntilOthersRun, roots.first == root {
            try await wait(for: .otherSandboxesRan(others))
        }
    }

    private func holds(_ signal: Signal) -> Bool {
        switch signal {
        case .everyBuildArrived: arrivedBuilds >= sandboxes
        case .firstTestStarted: firstTestStartedAt != nil
        case .everySandboxStartedATest:
            Set(roots).subtracting(brokenRoots).isSubset(of: Set(testRunsByRoot.keys))
        case .otherSandboxesRan(let runs):
            testRunsByRoot.filter { $0.key != roots.first }.values.reduce(0, +) >= runs
        }
    }

    private func wait(for signal: Signal) async throws {
        if holds(signal) { return }
        let waiter = SignalWaiter()
        waiting.append((signal, waiter))
        try await waiter.wait(for: "\(signal)", limit: waitLimit)
    }

    private func wake() {
        let ready = waiting.filter { holds($0.signal) }
        waiting.removeAll { holds($0.signal) }
        for waiter in ready { waiter.waiter.resume() }
    }
}
