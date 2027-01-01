import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite(.tags(.integration))
struct DiscoveryPipelineIntegrationTests {
    private let pipeline = DiscoveryPipeline()

    @Test("Given CalcApp fixture, when run, then mutants are discovered across all source files")
    func discoversAllSourceFiles() async throws {
        let input = makeInput()
        let result = try await pipeline.run(input: input)

        let files = Set(result.mutants.map { URL(fileURLWithPath: $0.filePath).lastPathComponent })
        #expect(files.contains("Calculator.swift"))
        #expect(files.contains("Validator.swift"))
        #expect(files.contains("Logic.swift"))
    }

    @Test("Given CalcApp fixture, when run, then every schematized file declares its own __swiftMutationTestingID")
    func everySchematizedFileDeclaresItsOwnIDVariable() async throws {
        let input = makeInput()
        let result = try await pipeline.run(input: input)

        #expect(!result.schematizedFiles.isEmpty)
        for file in result.schematizedFiles {
            #expect(file.schematizedContent.hasSuffix(SupportDeclarations.perFile(for: file.originalPath) + "\n"))
        }
    }

    @Test("Given CalcApp fixture, when run, then function-body mutations produce schematized files")
    func functionBodyMutationsAreSchematized() async throws {
        let input = makeInput()
        let result = try await pipeline.run(input: input)

        #expect(!result.schematizedFiles.isEmpty)
        let allContent = result.schematizedFiles.map { $0.schematizedContent }.joined()
        #expect(allContent.contains("switch __swiftMutationTestingID"))
        #expect(allContent.contains("swift-mutation-testing_"))
    }

    @Test("Given CalcApp fixture with excludePatterns for Logic.swift, when run, then Logic.swift has no mutants")
    func excludePatternsExcludesMatchingFiles() async throws {
        let input = makeInput(excludePatterns: ["Logic.swift"])
        let result = try await pipeline.run(input: input)

        let logicMutants = result.mutants.filter {
            URL(fileURLWithPath: $0.filePath).lastPathComponent == "Logic.swift"
        }
        #expect(logicMutants.isEmpty)
    }

    @Test("Given a project with several files, when only one is included, then its mutants equal a full run's")
    func includedFileKeepsTheMutantsOfAFullRun() async throws {
        let full = try await pipeline.run(input: makeInput())
        let one = try await pipeline.run(input: makeInput(includePatterns: ["Sources/Calculator.swift"]))

        let expected = Set(
            full.mutants.filter { URL(fileURLWithPath: $0.filePath).lastPathComponent == "Calculator.swift" }
                .map(\.fingerprint)
        )
        #expect(!expected.isEmpty)
        #expect(Set(one.mutants.map(\.fingerprint)) == expected)
        #expect(one.mutants.count == expected.count)
    }

    @Test("Given a project with ranges, when run with the experimental tier, then range mutants are planned")
    func rangesProduceSwapRangeMutants() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let sources = dir.appendingPathComponent("Sources")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try "func sum(_ n: Int) -> Int {\n    var total = 0\n    for i in 1...n { total += i }\n    return total\n}\n"
            .write(to: sources.appendingPathComponent("Range.swift"), atomically: true, encoding: .utf8)
        let input = makeDiscoveryInput(
            projectPath: dir.path, sourcesPath: sources.path,
            operators: OperatorRegistry.operatorNames(upTo: .experimental)
        )

        let result = try await pipeline.run(input: input)

        let ranges = result.mutants.filter { $0.operatorIdentifier == "SwapRangeOperator" }
        #expect(ranges.map(\.description) == ["... → ..<"])
        #expect(ranges.allSatisfy { $0.isSchematizable })
        #expect(!result.mutants.contains { $0.operatorIdentifier == "ArithmeticOperatorReplacement" })
    }

    @Test(
        "Given a void function of one call, when run with the experimental tier, then only the body operator mutates it"
    )
    func aOneCallVoidFunctionIsEmptiedNotTrimmed() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let sources = dir.appendingPathComponent("Sources")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try "final class Store {\n    var items: [Int] = []\n    func save(_ x: Int) { items.append(x) }\n}\n"
            .write(to: sources.appendingPathComponent("Store.swift"), atomically: true, encoding: .utf8)
        let input = makeDiscoveryInput(
            projectPath: dir.path, sourcesPath: sources.path,
            operators: OperatorRegistry.operatorNames(upTo: .experimental)
        )

        let result = try await pipeline.run(input: input)

        #expect(result.mutants.map(\.operatorIdentifier) == ["RemoveVoidFunctionBody"])
        #expect(result.mutants.map(\.description) == ["empty the body of save()"])
        #expect(result.mutants.allSatisfy { $0.isSchematizable })
    }

    @Test("Given CalcApp fixture with specific operators, when run, then only those operators produce mutants")
    func specificOperatorsAreRespected() async throws {
        let input = makeInput(operators: ["RelationalOperatorReplacement"])
        let result = try await pipeline.run(input: input)

        #expect(!result.mutants.isEmpty)
        #expect(
            result.mutants.allSatisfy { $0.operatorIdentifier == "RelationalOperatorReplacement" }
        )
    }

    @Test("Given source with @SwiftMutationTestingDisabled function, when run, then no mutants from suppressed scope")
    func suppressedFunctionProducesNoMutants() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = """
            @SwiftMutationTestingDisabled
            func suppressed(_ a: Int, _ b: Int) -> Int { a + b }

            func active(_ a: Int, _ b: Int) -> Int { a + b }
            """
        try source.write(to: dir.appendingPathComponent("Mixed.swift"), atomically: true, encoding: .utf8)

        let input = DiscoveryInput(
            projectPath: dir.path,
            projectType: .xcode(scheme: "Scheme", destination: "platform=macOS"),
            timeout: 60,
            concurrency: 1,
            noCache: false,
            sourcesPath: dir.path,
            excludePatterns: [],
            operators: ["ArithmeticOperatorReplacement"]
        )
        let result = try await pipeline.run(input: input)

        #expect(result.mutants.count == 1)
        #expect(result.mutants[0].originalText == "+")
    }

    @Test("Given a directive naming one operator, when run, then only that operator is missing from the declaration")
    func aDirectiveNamingOneOperatorKeepsTheOthers() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = """
            // swift-mutation-testing:disable ArithmeticOperatorReplacement
            func f(_ a: Int, _ b: Int) -> Int { a < b ? a + b : 0 }
            """
        try source.write(to: dir.appendingPathComponent("Named.swift"), atomically: true, encoding: .utf8)

        let input = DiscoveryInput(
            projectPath: dir.path,
            projectType: .xcode(scheme: "Scheme", destination: "platform=macOS"),
            timeout: 60,
            concurrency: 1,
            noCache: false,
            sourcesPath: dir.path,
            excludePatterns: [],
            operators: ["ArithmeticOperatorReplacement", "SwapTernary", "RelationalOperatorReplacement"]
        )
        let result = try await pipeline.run(input: input)

        let operators = Set(result.mutants.map(\.operatorIdentifier))
        #expect(operators == ["SwapTernary", "RelationalOperatorReplacement"])
    }

    @Test("Given CalcApp fixture, when run, then mutant IDs use correct sequential format")
    func mutantIDsAreSequentiallyIndexed() async throws {
        let input = makeInput()
        let result = try await pipeline.run(input: input)

        let ids = result.mutants.map { $0.id }
        for (index, id) in ids.enumerated() {
            #expect(id == "swift-mutation-testing_\(index)")
        }
    }

    @Test("Given CalcApp fixture, when run, then RunnerInput contract fields map from DiscoveryInput")
    func runnerInputContractFieldsMapCorrectly() async throws {
        let input = makeInput()
        let result = try await pipeline.run(input: input)

        #expect(result.projectPath == calcAppURL().path)
        #expect(result.projectType == .xcode(scheme: "CalcApp", destination: "platform=macOS"))
        #expect(result.timeout == 60)
        #expect(result.concurrency == 1)
        #expect(!result.noCache)
    }
}

extension DiscoveryPipelineIntegrationTests {
    private func calcAppURL() -> URL {
        URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "Fixtures/CalcApp")
    }

    private func makeInput(
        excludePatterns: [String] = [],
        operators: [String] = [],
        includePatterns: [String] = []
    ) -> DiscoveryInput {
        let root = calcAppURL()
        return DiscoveryInput(
            projectPath: root.path,
            projectType: .xcode(scheme: "CalcApp", destination: "platform=macOS"),
            timeout: 60,
            concurrency: 1,
            noCache: false,
            sourcesPath: root.appending(path: "Sources").path,
            excludePatterns: excludePatterns,
            operators: operators,
            includePatterns: includePatterns
        )
    }
}
