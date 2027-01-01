import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite(.tags(.integration), .serialized, .notInsideAMutationRun, .macOSOnly)
struct XcodeTestPlanIntegrationTests {
    @Test(
        "Given two test plans, the default in two configurations, when run, then it runs every mutant once, activated"
    )
    func theDefaultPlanRunsTheMutants() async throws {
        let fixture = try FixtureCopy.make("CalcAppPlan")
        defer { fixture.remove() }
        let reportPath = fixture.url.appendingPathComponent("r.json").path
        let launcher = CountingLauncher(wrapping: XcodeProcessLauncher())

        let result = await SwiftMutationTesting.run(
            args: Self.arguments(for: fixture, reportPath: reportPath), launcher: launcher
        )

        #expect(result == .success)
        let mutants = try Self.mutantsByFile(at: reportPath)
        let killed = mutants.values.flatMap { $0 }.filter { $0.status == "Killed" }
        #expect(!killed.isEmpty)
        #expect(killed.allSatisfy { $0.activated == true })
        #expect(killed.allSatisfy { Set($0.killedBy ?? []).count == ($0.killedBy ?? []).count })
        #expect(mutants["/Sources/Validator.swift"]?.contains { $0.status == "Killed" } == true)
        let builds = await launcher.requests.filter { $0.arguments.first == "build-for-testing" }
        #expect(builds.count == 1)
    }

    @Test(
        "Given -testPlan names the plan that skips a test, when run, then the build honours it and the runs drop it"
    )
    func aNamedPlanIsHonoured() async throws {
        let fixture = try FixtureCopy.make("CalcAppPlan")
        defer { fixture.remove() }
        let reportPath = fixture.url.appendingPathComponent("r.json").path
        let launcher = CountingLauncher(wrapping: XcodeProcessLauncher())

        let result = await SwiftMutationTesting.run(
            args: Self.arguments(for: fixture, reportPath: reportPath)
                + ["--xcodebuild-arg", "-testPlan", "--xcodebuild-arg", "Smoke"],
            launcher: launcher
        )

        #expect(result == .success)
        let mutants = try Self.mutantsByFile(at: reportPath)
        #expect(mutants["/Sources/Calculator.swift"]?.contains { $0.status == "Killed" } == true)
        #expect(mutants["/Sources/Validator.swift"]?.allSatisfy { $0.status != "Killed" } == true)
        let requests = await launcher.requests
        let builds = requests.filter { $0.arguments.first == "build-for-testing" }
        let tests = requests.filter { $0.arguments.first == "test-without-building" }
        #expect(builds.allSatisfy { $0.arguments.contains("-testPlan") })
        #expect(!tests.isEmpty)
        #expect(tests.allSatisfy { !$0.arguments.contains("-testPlan") })
    }

    private static func arguments(for fixture: FixtureCopy, reportPath: String) -> [String] {
        [
            fixture.url.path, "--scheme", "CalcApp", "--destination", "platform=macOS", "--no-cache", "--quiet",
            "--operator-tier", "experimental", "--output", reportPath,
        ]
    }

    private static func mutantsByFile(at path: String) throws -> [String: [MutationReportMutant]] {
        let payload = try JSONDecoder().decode(
            MutationReportPayload.self, from: Data(contentsOf: URL(fileURLWithPath: path))
        )
        return payload.files.mapValues(\.mutants)
    }
}
