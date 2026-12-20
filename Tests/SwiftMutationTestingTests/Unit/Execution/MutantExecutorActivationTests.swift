import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("MutantExecutor — activation")
struct MutantExecutorActivationTests {

    @Test("Given the suite passes and the mutated code ran, when executed, then the mutant survived")
    func aSurvivorWhoseCodeRanSurvives() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let results = try await execute(in: dir, launcher: MarkerWritingLauncher(full: .survived(writesMarker: true)))

        #expect(results.map(\.status) == [.survived])
        #expect(results.map(\.activated) == [true])
    }

    @Test("Given the suite passes and the mutated code never ran, when executed, then the mutant has no coverage")
    func aSurvivorWhoseCodeNeverRanHasNoCoverage() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let results = try await execute(in: dir, launcher: MarkerWritingLauncher(full: .survived(writesMarker: false)))

        #expect(results.map(\.status) == [.noCoverage])
        #expect(results.map(\.activated) == [false])
    }

    @Test("Given a kill without activation that repeats, when executed, then it stands, unactivated")
    func aRepeatedKillWithoutActivationIsKeptAndFlagged() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let launcher = MarkerWritingLauncher(full: .killed(by: "flaky()", writesMarker: true), activates: ["m1"])

        let results = try await execute(in: dir, mutantIDs: ["m0", "m1"], launcher: launcher)
            .sorted { $0.descriptor.id < $1.descriptor.id }

        #expect(results.map(\.status) == [.killed(by: "flaky()"), .killed(by: "flaky()")])
        #expect(results.map(\.activated) == [false, true])
        #expect(await launcher.fullRuns(of: "m0") == 2)
    }

    @Test("Given a kill without activation that passes when run again, when executed, then the second run decides")
    func aFlakyKillIsJudgedByTheRerun() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let launcher = MarkerWritingLauncher(
            full: .killed(by: "flaky()", writesMarker: false), rerun: .survived(writesMarker: false)
        )

        let results = try await execute(in: dir, launcher: launcher)

        #expect(results.map(\.status) == [.noCoverage])
        #expect(results.map(\.activated) == [false])
        #expect(await launcher.fullRuns(of: "m0") == 2)
    }

    @Test("Given a kill whose mutated code ran, when executed, then it is not run again")
    func anActivatedKillRunsOnce() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let launcher = MarkerWritingLauncher(full: .killed(by: "check()", writesMarker: true))

        let results = try await execute(in: dir, launcher: launcher)

        #expect(results.map(\.status) == [.killed(by: "check()")])
        #expect(await launcher.fullRuns(of: "m0") == 1)
    }

    @Test("Given only the targeted run reached the mutated code, when executed, then the mutant counts as activated")
    func activationInEitherRunCounts() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let launcher = MarkerWritingLauncher(
            full: .survived(writesMarker: false), targeted: .survived(writesMarker: true)
        )

        let results = try await execute(in: dir, withSuite: true, launcher: launcher)

        #expect(results.map(\.status) == [.survived])
        #expect(results.map(\.activated) == [true])
    }

    @Test("Given a verdict and its activation in the cache, when executed again, then both come back from it")
    func cachedResultsKeepTheirActivation() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        _ = try await execute(
            in: dir, noCache: false, launcher: MarkerWritingLauncher(full: .survived(writesMarker: false))
        )

        let results = try await execute(
            in: dir, noCache: false, launcher: MarkerWritingLauncher(full: .survived(writesMarker: true))
        )

        #expect(results.map(\.status) == [.noCoverage])
        #expect(results.map(\.activated) == [false])
        #expect(results.map(\.testDuration) == [0])
        #expect(results.map(\.fromCache) == [true])
    }

    // MARK: - Helpers

    private func execute(
        in dir: URL,
        withSuite: Bool = false,
        noCache: Bool = true,
        mutantIDs: [String] = ["m0"],
        launcher: MarkerWritingLauncher
    ) async throws -> [ExecutionResult] {
        let sourceFile = dir.appendingPathComponent("Foo.swift")
        if !FileManager.default.fileExists(atPath: sourceFile.path) {
            try "let x = true".write(to: sourceFile, atomically: true, encoding: .utf8)
        }
        if withSuite {
            let tests = dir.appendingPathComponent("Tests/PkgTests")
            try FileManager.default.createDirectory(at: tests, withIntermediateDirectories: true)
            try "@Suite struct FooTests {}".write(
                to: tests.appendingPathComponent("FooTests.swift"), atomically: true, encoding: .utf8
            )
        }

        return try await MutantExecutor(
            configuration: makeRunnerConfiguration(projectPath: dir.path, projectType: .spm, noCache: noCache),
            launcher: launcher
        ).execute(
            makeRunnerInput(
                projectPath: dir.path, projectType: .spm, noCache: noCache,
                schematizedFiles: [SchematizedFile(originalPath: sourceFile.path, schematizedContent: "let x = false")],
                mutants: mutantIDs.enumerated().map {
                    makeMutantDescriptor(id: $1, filePath: sourceFile.path, utf8Offset: $0, isSchematizable: true)
                }
            )
        )
    }
}

extension MutantExecutorActivationTests {
    @Test(
        "Given a measured multi-request run, when an activated failure stops the first child, then the killer settles it"
    )
    func deadlineActivatedKill() async throws {
        let launcher = DeadlineLauncher { _, _ in .init(code: 1, output: DeadlineFixture.failure) }
        var fixture = try await DeadlineFixture(launcher: launcher)
        defer { fixture.cleanUp() }
        fixture.useBothLibraries()
        let results = try await fixture.execute()
        #expect(results.map(\.status) == [.killed(by: "a()")])
        #expect(await launcher.requests.map(\.timeout) == [26])
        #expect(await launcher.requests.first?.stopRule == .firstTestFailure)
    }

    @Test("Given unactivated kills and crashes, when stragglers finish, then serial reruns get the full limit")
    func deadlineUnactivatedReruns() async throws {
        let launcher = DeadlineLauncher { request, index in
            if request.activeID == "m2", index == 1 { return .init(code: -1) }
            let output = request.activeID == "m1" ? "Fatal error" : DeadlineFixture.failure
            return .init(code: 1, output: output, activates: false)
        }
        let fixture = try await DeadlineFixture(count: 3, workers: 3, launcher: launcher)
        defer { fixture.cleanUp() }
        let results = try await fixture.execute()
        let requests = await launcher.requests
        #expect(requests.map(\.timeout) == [11, 11, 11, 90, 90, 90])
        #expect(requests.dropFirst(3).first?.activeID == "m2")
        #expect(Set(requests.suffix(2).map(\.activeID)) == ["m0", "m1"])
        #expect(await launcher.peak == 1)
        #expect(results.map(\.status) == [.killed(by: "a()"), .killedByCrash, .killed(by: "a()")])
        #expect(results.allSatisfy { $0.activated == false })
    }

    @Test(
        "Given cached and unreached siblings, when the only measured mutant times out, then fresh activation decides coverage"
    )
    func deadlineLoneMeasuredMutant() async throws {
        let launcher = DeadlineLauncher { _, index in
            index == 1 ? .init(code: -1) : .init(activates: false)
        }
        var fixture = try await DeadlineFixture(count: 3, launcher: launcher)
        defer { fixture.cleanUp() }
        let key = try #require(TestCoverage.key(for: fixture.mutants[2]))
        fixture.context.coverage?.sites[key] = nil
        await fixture.stage.deps.cacheStore.store(status: .survived, for: MutantCacheKey.make(for: fixture.mutants[1]))
        let results = try await fixture.execute()
        #expect(results.map(\.status) == [.noCoverage, .survived, .noCoverage])
        #expect(results.first?.activated == false)
        #expect(results[1].fromCache)
        #expect(await launcher.requests.map(\.activeID) == ["m0", "m0"])
        #expect(await launcher.requests.map(\.timeout) == [11, 90])
    }
}
