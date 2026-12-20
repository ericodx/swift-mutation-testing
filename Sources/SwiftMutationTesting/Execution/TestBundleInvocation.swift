import Foundation

struct TestBundleInvocation: Sendable {

    static let noTestsExitCode: Int32 = 69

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
        selections(
            filter: filter, mutantID: mutantID, workingDirectory: workingDirectory, timeout: timeout, options: options
        ).map(\.request)
    }

    struct Selection {
        let request: ProcessRequest
        let bundleURL: URL
        let tests: [TestReference]
    }

    func selections(
        filter: String?, mutantID: String, workingDirectory: URL, timeout: Double, options: Options
    ) -> [Selection] {
        let environment = Self.environment(mutantID: mutantID, activationFile: options.activationFile)
        let order: [TestingFramework] = framework == .xctest ? [.xctest, .swiftTesting] : [.swiftTesting, .xctest]

        return order.filter { options.libraries.contains($0) }.compactMap { library in
            let tests = options.reaching?.filter { $0.library == library }
            let candidate: ProcessRequest?
            switch library {
            case .xctest:
                candidate = xctestRequest(
                    filter: filter, tests: tests?.map(\.id), environment: environment,
                    workingDirectory: workingDirectory, timeout: timeout
                )
            case .swiftTesting:
                candidate = swiftTestingRequest(
                    filter: filter, tests: tests?.map(\.id), environment: environment,
                    workingDirectory: workingDirectory, timeout: timeout,
                    collectingCoverage: options.coverageDirectory != nil
                )
            }
            guard var request = candidate else { return nil }
            if let coverageDirectory = options.coverageDirectory {
                request = Self.collecting(request, in: coverageDirectory)
            }
            if options.stoppingAtFirstFailure { request = request.stopping(at: .firstTestFailure) }
            return Selection(request: request, bundleURL: bundleURL, tests: tests ?? [])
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

    static func swiftTestingFilter(for id: String) -> String {
        "^" + NSRegularExpression.escapedPattern(for: id) + "/"
    }

    // MARK: - Private

    private var executableURL: URL {
        bundleURL
            .appendingPathComponent("Contents/MacOS")
            .appendingPathComponent(bundleURL.deletingPathExtension().lastPathComponent)
    }

    private func xctestRequest(
        filter: String?,
        tests: [String]?,
        environment: [String: String],
        workingDirectory: URL,
        timeout: Double
    ) -> ProcessRequest? {
        var arguments: [String] = []
        if let tests {
            guard !tests.isEmpty else { return nil }
            arguments += ["-XCTest", tests.joined(separator: ",")]
        } else if let filter {
            arguments += ["-XCTest", filter]
        }
        arguments.append(bundleURL.path)

        return ProcessRequest(
            executableURL: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: ["xctest"] + arguments,
            environment: nil,
            additionalEnvironment: environment,
            workingDirectoryURL: workingDirectory,
            timeout: timeout
        )
    }

    private func swiftTestingRequest(
        filter: String?,
        tests: [String]?,
        environment: [String: String],
        workingDirectory: URL,
        timeout: Double,
        collectingCoverage: Bool = false
    ) -> ProcessRequest? {
        var arguments = [
            "--test-bundle-path", executableURL.path,
            executableURL.path,
            "--testing-library", "swift-testing",
        ]
        if let tests {
            guard !tests.isEmpty else { return nil }
            arguments += tests.flatMap { ["--filter", Self.swiftTestingFilter(for: $0)] }
        } else if let filter {
            arguments += ["--filter", filter]
        }
        if collectingCoverage { arguments += Self.coverageEventStreamArguments }

        return ProcessRequest(
            executableURL: URL(fileURLWithPath: DeveloperToolchain.testingHelperPath),
            arguments: arguments,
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
