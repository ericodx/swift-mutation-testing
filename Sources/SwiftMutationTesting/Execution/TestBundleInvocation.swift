import Foundation

struct TestBundleInvocation: Sendable {

    static let noTestsExitCode: Int32 = 69

    // Stay below Foundation's 4,096 argument limit and leave half of macOS ARG_MAX for the environment.
    static let maximumArguments = 2_048
    static let maximumArgumentBytes = 512 * 1_024

    static func reportsNoTests(exitCode: Int32, output: String) -> Bool {
        exitCode == noTestsExitCode || output.contains("Executed 0 tests")
    }

    static func bundleURLs(in sandbox: Sandbox) -> [URL] {
        let products = sandbox.rootURL.appendingPathComponent(".build/out/Products/Debug")
        let candidates =
            (try? FileManager.default.contentsOfDirectory(at: products, includingPropertiesForKeys: nil)) ?? []

        return
            candidates
            .filter { $0.pathExtension == "xctest" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    struct Options: Sendable {
        var libraries: Set<TestingFramework> = TestBundle.allLibraries
        var stoppingAtFirstFailure = true
        var activationFile: String?
        var reaching: [TestReference]?
        var coverageDirectory: URL?
    }

    let bundleURL: URL
    let framework: TestingFramework

    func requests(
        filter: String?,
        mutantID: String,
        workingDirectory: URL,
        timeout: Double,
        options: Options = Options()
    ) -> [ProcessRequest] {
        let environment = Self.environment(mutantID: mutantID, activationFile: options.activationFile)
        let xctest = xctestRequests(
            filter: filter, tests: options.reaching.map { Self.tests(of: .xctest, in: $0) },
            environment: environment, workingDirectory: workingDirectory, timeout: timeout
        )
        let swiftTesting = swiftTestingRequests(
            filter: filter, tests: options.reaching.map { Self.tests(of: .swiftTesting, in: $0) },
            environment: environment, workingDirectory: workingDirectory, timeout: timeout,
            collectingCoverage: options.coverageDirectory != nil
        )

        let ordered: [(TestingFramework, [ProcessRequest])] =
            framework == .xctest
            ? [(.xctest, xctest), (.swiftTesting, swiftTesting)]
            : [(.swiftTesting, swiftTesting), (.xctest, xctest)]

        let requests = ordered.filter { options.libraries.contains($0.0) }.flatMap { $0.1 }
        return requests.map { request in
            var request = request
            if let coverageDirectory = options.coverageDirectory {
                request = Self.collecting(request, in: coverageDirectory)
            }
            return options.stoppingAtFirstFailure ? request.stopping(at: .firstTestFailure) : request
        }
    }

    static func collecting(_ request: ProcessRequest, in directory: URL) -> ProcessRequest {
        let url = directory.appendingPathComponent("coverage-\(UUID().uuidString).log")
        var collecting = request.capturingOutput(at: url)
        collecting.additionalEnvironment[SupportDeclarations.coverageEnvironmentVariable] = url.path
        return collecting
    }

    static func environment(
        mutantID: String, activationFile: String?, coverageFile: String? = nil
    ) -> [String: String] {
        var environment = ["__SWIFT_MUTATION_TESTING_ACTIVE": mutantID]
        if let activationFile {
            environment[ActivationMarker.environmentVariable] = activationFile
        }
        if let coverageFile {
            environment[SupportDeclarations.coverageEnvironmentVariable] = coverageFile
            environment[SupportDeclarations.coverageRedirectVariable] = "1"
        }
        return environment
    }

    static let coverageEventStreamArguments = [
        "--no-parallel", "--event-stream-output-path", "/dev/fd/2", "--event-stream-version", "0",
    ]

    static func tests(of library: TestingFramework, in reaching: [TestReference]) -> [String] {
        reaching.filter { $0.library == library }.map(\.id)
    }

    static func swiftTestingFilter(for id: String) -> String {
        "^" + NSRegularExpression.escapedPattern(for: id) + "/"
    }

    // MARK: - Private

    private var executableURL: URL {
        bundleURL
            .appendingPathComponent("Contents/MacOS")
            .appendingPathComponent(bundleURL.deletingPathExtension().lastPathComponent)
    }

    private static func filterBatches(
        for library: TestingFramework, tests: [String]?, filter: String?, fixedArguments: [String]
    ) -> [[String]] {
        guard let tests else { return [filter.map { [$0] } ?? []] }

        let swiftTesting = library == .swiftTesting
        let limit = swiftTesting ? (maximumArguments - fixedArguments.count) / 2 : Int.max
        let available = maximumArgumentBytes - fixedArguments.reduce(0) { $0 + $1.utf8.count + 1 }
        var batches: [[String]] = []
        var batch: [String] = []
        var bytes = 0

        for id in tests {
            let value = swiftTesting ? swiftTestingFilter(for: id) : id
            // Each XCTest ID accounts for a comma or the final NUL. Swift Testing repeats the flag.
            let size = value.utf8.count + 1 + (swiftTesting ? "--filter".utf8.count + 1 : 0)
            // A single unsplittable ID requires one unfiltered run of this library.
            guard size <= available else { return [[]] }
            if batch.count == limit || bytes + size > available {
                batches.append(batch)
                batch = []
                bytes = 0
            }
            batch.append(value)
            bytes += size
        }
        if !batch.isEmpty { batches.append(batch) }
        return batches
    }

    private func xctestRequests(
        filter: String?,
        tests: [String]?,
        environment: [String: String],
        workingDirectory: URL,
        timeout: Double
    ) -> [ProcessRequest] {
        let batches = Self.filterBatches(
            for: .xctest, tests: tests, filter: filter, fixedArguments: ["xctest", "-XCTest", bundleURL.path]
        )
        return batches.map { batch in
            let selection = batch.isEmpty ? [] : ["-XCTest", batch.joined(separator: ",")]
            return ProcessRequest(
                executableURL: URL(fileURLWithPath: "/usr/bin/xcrun"),
                arguments: ["xctest"] + selection + [bundleURL.path],
                environment: nil,
                additionalEnvironment: environment,
                workingDirectoryURL: workingDirectory,
                timeout: timeout
            )
        }
    }

    private func swiftTestingRequests(
        filter: String?,
        tests: [String]?,
        environment: [String: String],
        workingDirectory: URL,
        timeout: Double,
        collectingCoverage: Bool = false
    ) -> [ProcessRequest] {
        let arguments = [
            "--test-bundle-path", executableURL.path,
            executableURL.path,
            "--testing-library", "swift-testing",
        ]
        let coverage = collectingCoverage ? Self.coverageEventStreamArguments : []
        let batches = Self.filterBatches(
            for: .swiftTesting, tests: tests, filter: filter, fixedArguments: arguments + coverage
        )
        return batches.map { batch in
            ProcessRequest(
                executableURL: URL(fileURLWithPath: DeveloperToolchain.testingHelperPath),
                arguments: arguments + batch.flatMap { ["--filter", $0] } + coverage,
                environment: nil,
                additionalEnvironment: Uniquing.keepingFirst(
                    environment.map { ($0.key, $0.value) } + [
                        ("DYLD_FRAMEWORK_PATH", DeveloperToolchain.frameworksPath),
                        ("DYLD_LIBRARY_PATH", DeveloperToolchain.librariesPath),
                    ]
                ),
                workingDirectoryURL: workingDirectory,
                timeout: timeout
            )
        }
    }
}

enum DeveloperToolchain {

    nonisolated(unsafe) static var developerPath: String = resolveDeveloperPath()

    static func resolveDeveloperPath(
        running executable: URL = URL(fileURLWithPath: "/usr/bin/xcode-select"),
        arguments: [String] = ["-p"]
    ) -> String {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        guard (try? process.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return (String(bytes: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var testingHelperPath: String {
        "\(developerPath)/Toolchains/XcodeDefault.xctoolchain/usr/libexec/swift/pm/swiftpm-testing-helper"
    }

    static var frameworksPath: String {
        "\(developerPath)/Platforms/MacOSX.platform/Developer/Library/Frameworks"
    }

    static var librariesPath: String {
        "\(developerPath)/Platforms/MacOSX.platform/Developer/usr/lib"
    }
}
