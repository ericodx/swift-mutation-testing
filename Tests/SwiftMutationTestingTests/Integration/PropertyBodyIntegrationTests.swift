import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite(.tags(.integration), .serialized, .notInsideAMutationRun)
struct PropertyBodyIntegrationTests {
    @Test("Given three property schemas in Swift 6, when run, then only executing each body activates its mutant")
    func propertyBodiesActivateOnExecution() async throws {
        let fixture = try FixtureCopy.make("CalcModules")
        defer { fixture.remove() }
        let sandbox = Sandbox(rootURL: fixture.url)
        let sources = fixture.url.appending(path: "Sources/CoreA")
        let tests = fixture.url.appending(path: "Tests/CoreATests")
        try FileHelpers.write(PropertyBodyFixture.code, named: "Bounds.swift", in: sources)
        try FileHelpers.write(Self.testSource, named: "BoundsTests.swift", in: tests)

        let input = try await DiscoveryPipeline().run(
            input: DiscoveryInput(
                projectPath: fixture.url.path, projectType: .spm, timeout: 60, concurrency: 1, noCache: true,
                sourcesPath: sources.appending(path: "Bounds.swift").path, excludePatterns: [],
                operators: ["LogicalOperatorReplacement", "SwapTernary"]
            )
        )
        let sites = try PropertyBodyFixture.sites()
        try #require(input.mutants.map(\.functionBodyStart) == [sites.getter, sites.stored, sites.returned])
        try #require(input.mutants.allSatisfy { $0.isSchematizable })
        let file = try #require(input.schematizedFiles.first)
        try FileHelpers.write(file.schematizedContent, named: "Bounds.swift", in: sources)

        // Build the complete schema once. No mutant can fall back to a separate build.
        _ = try await BuildStage(launcher: SPMProcessLauncher()).buildSPM(sandbox: sandbox, timeout: 120)
        let baseline = try await run("BoundsTests", mutantID: "", in: sandbox)
        try #require(baseline.status == .survived, "\(baseline.output)")
        #expect(!baseline.activated)
        for mutant in input.mutants {
            let key = try #require(TestCoverage.key(for: mutant))
            #expect(baseline.output.contains("\(SupportDeclarations.reachedMarker) \(key)\n"))
        }

        for mutant in input.mutants.dropFirst() {
            let read = try await run("obtainClosures", mutantID: mutant.id, in: sandbox)
            // A filter matching zero tests can also exit successfully.
            try #require(read.output.contains("Given both properties"), "\(read.output)")
            #expect(read.status == .survived, "\(read.output)")
            #expect(!read.activated, "Reading the property activated \(mutant.id)")
            #expect(!read.output.contains(SupportDeclarations.reachedMarker))
        }

        let callers = ["readGetter", "invokeStoredClosure", "invokeReturnedClosure"]
        for (mutant, caller) in zip(input.mutants, callers) {
            let result = try await run(caller, mutantID: mutant.id, in: sandbox)
            #expect(result.activated, "Expected \(caller) to activate \(mutant.id)")
            guard case .killed = result.status else {
                Issue.record("Expected \(caller) to kill \(mutant.id), got \(result.status)\n\(result.output)")
                continue
            }
        }
    }

    private func run(
        _ filter: String, mutantID: String, in sandbox: Sandbox
    ) async throws -> (status: ExecutionStatus, activated: Bool, output: String) {
        let marker = ActivationMarker(for: mutantID, in: sandbox)
        let environment = TestBundleInvocation.environment(mutantID: mutantID, activationFile: marker.path)
        let request = ToolRequests.swiftTest(in: sandbox, filter: filter, environment: environment, timeout: 60)
        let collecting = TestBundleInvocation.collecting(request, in: sandbox.rootURL)
        let result = try await SPMProcessLauncher().launchCapturing(collecting)
        let outcome = SPMResultParser().parse(exitCode: result.exitCode, output: result.output)
        return (outcome.asExecutionStatus, marker.wasWritten(), result.output)
    }

    private static let testSource = """
        import Testing
        @testable import CoreA

        @Suite struct BoundsTests {
            @Test("Given the last index, when reading the getter, then advancing is disallowed")
            func readGetter() {
                #expect(!Bounds().canAdvance)
            }

            @Test("Given the limit, when calling the stored closure, then it accepts the value")
            func invokeStoredClosure() {
                let bounds = Bounds()
                let check = bounds.check
                let verdict = withExtendedLifetime(bounds) { check.evaluate(3) }
                #expect(verdict == .accept)
            }

            @Test("Given an empty cache, when calling the returned closure, then it is not ready")
            func invokeReturnedClosure() async {
                let ready = Bounds().ready
                let result = await ready()
                #expect(!result)
            }

            @Test("Given both properties, when obtaining their closures, then neither body runs")
            func obtainClosures() {
                let bounds = Bounds()
                let closures = (bounds.check.evaluate, bounds.ready)
                withExtendedLifetime(closures) {}
            }
        }
        """
}
