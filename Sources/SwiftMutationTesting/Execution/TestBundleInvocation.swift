import Foundation

struct TestBundleInvocation: Sendable {

    static let noTestsExitCode: Int32 = 69

    static let maximumArguments = 2_048
    static let maximumArgumentBytes = 512 * 1_024

    static let productsDirectory = ".build/debug"

    static func reportsNoTests(exitCode: Int32, output: String) -> Bool {
        exitCode == noTestsExitCode || output.contains("Executed 0 tests")
    }

    static func bundleURLs(in sandbox: Sandbox) -> [URL] {
        let products = sandbox.rootURL.appendingPathComponent(productsDirectory)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: products.path)) ?? []

        return
            names
            .filter { $0.hasSuffix(".xctest") }
            .sorted()
            .map { products.appendingPathComponent($0) }
    }

    static func listingRequest(of productURL: URL, workingDirectory: URL, timeout: Double) -> ProcessRequest {
        ProcessRequest(
            executableURL: productURL, arguments: ["-l"], environment: nil, additionalEnvironment: [:],
            workingDirectoryURL: workingDirectory, timeout: timeout
        )
    }

    static func parseListing(_ output: String) -> [String] {
        output.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { XCTestIdentifier($0) != nil && !$0.contains(" ") }
    }

    static func tests(matching filter: String, in listing: [String]) -> [String] {
        listing.filter { XCTestIdentifier($0)?.matches(filter) == true }
    }

    struct Options: Sendable {
        var libraries: Set<TestingFramework> = TestBundle.allLibraries
        var stoppingAtFirstFailure = true
        var activationFile: String?
        var reaching: [TestReference]?
        var coverageDirectory: URL?
        var coverageStreamURL: URL?
    }

    let bundleURL: URL
    let framework: TestingFramework
    var launcher: String?
    let layout: TestProductLayout
    var xctestListing: [String]?

    init(
        bundleURL: URL, framework: TestingFramework, launcher: String? = nil, layout: TestProductLayout? = nil,
        xctestListing: [String]? = nil
    ) {
        self.bundleURL = bundleURL
        self.framework = framework
        self.launcher = launcher
        self.layout = layout ?? TestProductLayout(of: bundleURL)
        self.xctestListing = xctestListing
    }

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

        return order.filter { options.libraries.contains($0) }.flatMap { library -> [Selection] in
            let tests = options.reaching.map { Self.tests(of: library, in: $0) }
            let requests: [ProcessRequest]
            switch library {
            case .xctest:
                requests = xctestRequests(
                    filter: filter, tests: tests, environment: environment,
                    workingDirectory: workingDirectory, timeout: timeout
                )
            case .swiftTesting:
                requests = swiftTestingRequests(
                    filter: filter, tests: tests, environment: environment,
                    workingDirectory: workingDirectory, timeout: timeout,
                    collectingCoverage: options.coverageDirectory != nil,
                    eventStreamPath: options.coverageStreamURL?.path
                )
            }
            let reaching = options.reaching?.filter { $0.library == library } ?? []
            return requests.map { request in
                var request = request
                if let stream = options.coverageStreamURL, library == .swiftTesting {
                    request.additionalEnvironment[SupportDeclarations.coverageEnvironmentVariable] = stream.path
                } else if let coverageDirectory = options.coverageDirectory {
                    request = Self.collecting(request, in: coverageDirectory)
                }
                if options.stoppingAtFirstFailure { request = request.stopping(at: .firstTestFailure) }
                if let launcher { request = Self.launching(request, through: launcher) }
                return Selection(request: request, bundleURL: bundleURL, tests: reaching)
            }
        }
    }

    static func launching(_ request: ProcessRequest, through launcher: String) -> ProcessRequest {
        let loaderKeys = request.additionalEnvironment.keys.filter { $0.hasPrefix("DYLD_") }.sorted()
        return ProcessRequest(
            executableURL: URL(fileURLWithPath: launcher),
            arguments: ["/usr/bin/env"] + loaderKeys.map { "\($0)=\(request.additionalEnvironment[$0] ?? "")" }
                + [request.executableURL.path] + request.arguments,
            environment: request.environment,
            additionalEnvironment: request.additionalEnvironment.filter { !$0.key.hasPrefix("DYLD_") },
            workingDirectoryURL: request.workingDirectoryURL,
            timeout: request.timeout,
            stopRule: request.stopRule,
            discardsStandardError: request.discardsStandardError,
            outputURL: request.outputURL
        )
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

    static func eventStreamArguments(to path: String) -> [String] {
        ["--no-parallel", "--event-stream-output-path", path, "--event-stream-version", "0"]
    }

    static func tests(of library: TestingFramework, in reaching: [TestReference]) -> [String] {
        reaching.filter { $0.library == library }.map(\.id)
    }

    static func swiftTestingFilter(for id: String) -> String {
        "^" + NSRegularExpression.escapedPattern(for: id) + "/"
    }

    // MARK: - Private

    private var bundleBinaryURL: URL {
        bundleURL
            .appendingPathComponent("Contents/MacOS")
            .appendingPathComponent(bundleURL.deletingPathExtension().lastPathComponent)
    }

    private func executableXCTestSelection(filter: String?, tests: [String]?) -> [String]? {
        if let tests { return tests }
        guard let filter else { return nil }
        guard let xctestListing else { return [filter] }
        return Self.tests(matching: filter, in: xctestListing)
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
            let size = value.utf8.count + 1 + (swiftTesting ? "--filter".utf8.count + 1 : 0)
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
        if layout == .executable {
            let selected = executableXCTestSelection(filter: filter, tests: tests)
            let batches = Self.filterBatches(
                for: .xctest, tests: selected, filter: nil, fixedArguments: [bundleURL.path]
            )
            return batches.map { batch in
                ProcessRequest(
                    executableURL: bundleURL, arguments: batch, environment: nil, additionalEnvironment: environment,
                    workingDirectoryURL: workingDirectory, timeout: timeout
                )
            }
        }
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
        collectingCoverage: Bool = false,
        eventStreamPath: String? = nil
    ) -> [ProcessRequest] {
        let library = ["--testing-library", "swift-testing"]
        let executable: URL
        let arguments: [String]
        let loader: [(String, String)]
        switch layout {
        case .bundle:
            executable = URL(fileURLWithPath: DeveloperToolchain.testingHelperPath)
            arguments = ["--test-bundle-path", bundleBinaryURL.path, bundleBinaryURL.path] + library
            loader = [
                ("DYLD_FRAMEWORK_PATH", DeveloperToolchain.frameworkSearchPath),
                ("DYLD_LIBRARY_PATH", DeveloperToolchain.librariesPath),
            ]
        case .executable:
            executable = bundleURL
            arguments = library
            loader = []
        }
        let coverage = collectingCoverage ? Self.eventStreamArguments(to: eventStreamPath ?? "/dev/fd/2") : []
        let batches = Self.filterBatches(
            for: .swiftTesting, tests: tests, filter: filter, fixedArguments: arguments + coverage
        )
        return batches.map { batch in
            ProcessRequest(
                executableURL: executable,
                arguments: arguments + batch.flatMap { ["--filter", $0] } + coverage,
                environment: nil,
                additionalEnvironment: Uniquing.keepingFirst(environment.map { ($0.key, $0.value) } + loader),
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

    static var privateFrameworksPath: String {
        "\(developerPath)/Platforms/MacOSX.platform/Developer/Library/PrivateFrameworks"
    }

    static var frameworkSearchPath: String {
        "\(frameworksPath):\(privateFrameworksPath)"
    }

    static var librariesPath: String {
        "\(developerPath)/Platforms/MacOSX.platform/Developer/usr/lib"
    }
}
