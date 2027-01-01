import Foundation

@testable import SwiftMutationTesting

actor CoverageLauncher: ProcessLaunching {
    struct Run: Equatable {
        let mutantID: String
        let filters: [String]
    }

    static let bundle = "CoreTests"
    private static let passed = "✔ Test run with 2 tests in 1 suite passed after 0.1 seconds."

    private let bundle: String
    private let module: String

    private let sitesByTest: [String: [String]]
    private let outside: [String]
    private let durations: [String: Double]
    private let hangs: Bool
    private(set) var probes: [ProcessRequest] = []
    private(set) var launches: [ProcessRequest] = []
    private let killers: Set<String>
    private(set) var runs: [Run] = []
    private(set) var baselines: [Bool] = []
    private(set) var baselineFilters: [[String]] = []
    private let failingUnmutated: Set<String>

    init(
        sitesByTest: [String: [String]], outside: [String] = [], killers: Set<String> = [],
        bundle: String = CoverageLauncher.bundle, module: String? = nil, failingUnmutated: Set<String> = [],
        durations: [String: Double] = [:], hangs: Bool = false
    ) {
        self.bundle = bundle
        self.module = module ?? bundle
        self.durations = durations
        self.hangs = hangs
        self.sitesByTest = sitesByTest
        self.outside = outside
        self.killers = killers
        self.failingUnmutated = failingUnmutated
    }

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
        if request.arguments.first == "build" {
            let macOS = request.workingDirectoryURL
                .appendingPathComponent("\(TestBundleInvocation.productsDirectory)/\(bundle).xctest/Contents/MacOS")
            try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: macOS.appendingPathComponent(bundle).path, contents: Data())
            return (0, "")
        }

        if request.activeID.isEmpty { probes.append(request) } else { launches.append(request) }
        if request.arguments.first == "xctest" {
            return (TestBundleInvocation.noTestsExitCode, "")
        }

        guard request.executableURL.lastPathComponent == "swiftpm-testing-helper" else { return (0, "") }

        let mutantID = request.additionalEnvironment["__SWIFT_MUTATION_TESTING_ACTIVE"] ?? ""
        let arguments = request.arguments
        let filters = arguments.enumerated().filter { $1 == "--filter" }.map { arguments[$0.offset + 1] }

        let selected =
            filters.isEmpty
            ? Array(sitesByTest.keys)
            : sitesByTest.keys.filter { test in
                filters.contains { TestBundleInvocation.swiftTestingFilter(for: "\(module).\(test)") == $0 }
            }

        if mutantID.isEmpty {
            let collecting = request.additionalEnvironment[SupportDeclarations.coverageEnvironmentVariable] != nil
            baselines.append(collecting)
            baselineFilters.append(filters)
            if let failing = selected.sorted().first(where: { failingUnmutated.contains($0) }) {
                return (1, "✘ Test \"\(failing)\" failed after 0.001 seconds with 1 issue.")
            }
            return (0, collecting ? collectedOutput() : Self.passed)
        }

        runs.append(Run(mutantID: mutantID, filters: filters))
        if hangs { return (-1, "") }
        if let killer = selected.sorted().first(where: { killers.contains($0) }) {
            return (1, "✘ Test \"\(killer)\" failed after 0.001 seconds with 1 issue.")
        }
        return (0, "✔ Test run with 2 tests in 1 suite passed after 0.1 seconds.")
    }

    private func collectedOutput() -> String {
        var lines = outside.map { "\(SupportDeclarations.reachedMarker) \($0)" }
        for (test, sites) in sitesByTest.sorted(by: { $0.key < $1.key }) {
            let id = "\(module).\(test)/File.swift:1:1"
            lines.append(event("testStarted", id))
            lines += sites.map { "\(SupportDeclarations.reachedMarker) \($0)" }
            lines.append(event("testEnded", id, at: 1 + (durations[test] ?? 0)))
        }
        lines.append("✔ Test run with \(sitesByTest.count) tests in 1 suite passed after 0.1 seconds.")
        return lines.joined(separator: "\n")
    }

    private func event(_ kind: String, _ id: String, at time: Double = 1) -> String {
        "{\"kind\":\"event\",\"payload\":{\"instant\":{\"absolute\":\(time),\"since1970\":2},\"kind\":\"\(kind)\","
            + "\"messages\":[],\"testID\":\"\(id)\"},\"version\":0}"
    }
}
