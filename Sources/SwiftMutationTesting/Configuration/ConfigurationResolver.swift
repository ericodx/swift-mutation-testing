import Foundation

struct ConfigurationResolver: Sendable {
    static let fileName = ".swift-mutation-testing.yml"

    static let fileKeys: Set<String> = Set(
        [
            "scheme", "destination", "workspace", "project", "test-target", "timeout", "timeout-factor",
            "build-timeout", "concurrency", "no-cache", "no-warm-sandbox", "testing-framework", "keep-logs",
            "quiet", "timing", "diagnostics", "sources-path", "exclude", "exclude-patterns", "include", "exclude-calls",
            "operators", "disabled-mutators", "operator-tier", "min-score", "max-score-drop",
            "max-new-survivors", "max-integrity-warnings", "max-inconclusive", "baseline", "xcodebuild-args",
            "test-launcher",
        ] + ReportFormat.allCases.map(\.fileKey)
    )

    static let numericKeys: Set<String> = [
        "timeout", "build-timeout", "timeout-factor", "concurrency",
        "min-score", "max-score-drop", "max-new-survivors", "max-integrity-warnings", "max-inconclusive",
    ]

    static let booleanKeys: Set<String> = ["no-cache", "no-warm-sandbox", "quiet", "timing"]

    static let reservedXcodebuildArguments: Set<String> = [
        "build", "build-for-testing", "test", "test-without-building", "clean", "archive", "analyze",
        "-scheme", "-destination", "-derivedDataPath", "-workspace", "-project", "-xctestrun",
        "-resultBundlePath", "-only-testing", "-parallel-testing-enabled", "-collect-test-diagnostics",
    ]

    var fileSystem = FileSystem()
    var warn: @Sendable (String) -> Void = StandardError.write
    var supportsXcode = HostPlatform.supportsXcode

    func resolve(
        cliArguments: ParsedArguments,
        fileValues: [String: String]
    ) throws -> RunnerConfiguration {
        let projectPath = fileSystem.projectPath(cliArguments.projectPath)
        try rejectEmptyValues(in: fileValues)
        try validateFileValues(fileValues)
        warnAboutUnknownKeys(in: fileValues)
        let concurrency = try resolvedConcurrency(cli: cliArguments, fileValues: fileValues)

        let projectType = try resolveProjectType(
            cliArguments: cliArguments,
            fileValues: fileValues,
            projectPath: projectPath
        )

        let testingFramework = try resolvedTestingFramework(cli: cliArguments, fileValues: fileValues)
        let timeout = try resolvedTimeout(cli: cliArguments, fileValues: fileValues, projectType: projectType)
        let timeoutFactor = try resolvedTimeoutFactor(cli: cliArguments, fileValues: fileValues)
        let buildTimeout = try resolvedBuildTimeout(cli: cliArguments, fileValues: fileValues)

        let effectiveConcurrency = Self.effectiveConcurrency(
            requested: concurrency,
            projectType: projectType,
            testingFramework: testingFramework
        )

        let (xcodeContainer, xcodebuildArguments) = try resolveXcodeOptions(
            cli: cliArguments, fileValues: fileValues, projectType: projectType, projectPath: projectPath
        )

        return RunnerConfiguration(
            projectPath: projectPath,
            build: .init(
                projectType: projectType,
                xcodeContainer: xcodeContainer,
                xcodebuildArguments: xcodebuildArguments,
                testLauncher: try resolveTestLauncher(
                    cli: cliArguments, fileValues: fileValues, projectType: projectType, projectPath: projectPath
                ),
                testTarget: cliArguments.build.testTarget ?? fileValues["test-target"],
                timeout: timeout,
                timeoutFactor: timeoutFactor,
                buildTimeout: buildTimeout,
                concurrency: effectiveConcurrency,
                noCache: try cliArguments.build.noCache || flag(fileValues["no-cache"], key: "no-cache"),
                warmSandboxes: try !cliArguments.build.noWarmSandbox
                    && !flag(fileValues["no-warm-sandbox"], key: "no-warm-sandbox"),
                testingFramework: testingFramework
            ),
            reporting: try resolvedReporting(cli: cliArguments, fileValues: fileValues),
            filter: try resolvedFilter(cli: cliArguments, fileValues: fileValues),
            gate: try resolveGate(cli: cliArguments.gate, fileValues: fileValues, projectPath: projectPath)
        )
    }

    static func effectiveConcurrency(
        requested: Int,
        projectType: ProjectType,
        testingFramework: TestingFramework
    ) -> Int {
        guard case .xcode(_, let destination) = projectType else { return requested }
        guard SimulatorManager.requiresSimulatorPool(for: destination) else { return 1 }
        guard testingFramework != .xctest else { return 1 }

        return requested
    }

    private func resolveProjectType(
        cliArguments: ParsedArguments,
        fileValues: [String: String],
        projectPath: String
    ) throws -> ProjectType {
        let scheme = cliArguments.build.scheme ?? fileValues["scheme"]
        let destination = cliArguments.build.destination ?? fileValues["destination"]

        let namesContainer = Self.containerFlags(cli: cliArguments, fileValues: fileValues) != (nil, nil)
        if scheme == nil && destination == nil && !namesContainer && hasSPMPackage(at: projectPath) {
            return .spm
        }

        guard supportsXcode else {
            throw UsageError(message: HostPlatform.xcodeUnsupported)
        }

        guard let scheme else {
            throw UsageError(message: "--scheme is required")
        }

        guard let destination else {
            throw UsageError(message: "--destination is required")
        }

        return .xcode(scheme: scheme, destination: destination)
    }

    private static func containerFlags(
        cli: ParsedArguments, fileValues: [String: String]
    ) -> (workspace: String?, project: String?) {
        if cli.build.workspace != nil || cli.build.xcodeProject != nil {
            return (cli.build.workspace, cli.build.xcodeProject)
        }
        return (fileValues["workspace"], fileValues["project"])
    }

    private func resolveXcodeOptions(
        cli: ParsedArguments, fileValues: [String: String], projectType: ProjectType, projectPath: String
    ) throws -> (container: XcodeContainer?, arguments: [String]) {
        (
            try resolveXcodeContainer(
                cli: cli, fileValues: fileValues, projectType: projectType, projectPath: projectPath
            ),
            try resolveXcodebuildArguments(cli: cli, fileValues: fileValues, projectType: projectType)
        )
    }

    private func resolveXcodeContainer(
        cli: ParsedArguments, fileValues: [String: String], projectType: ProjectType, projectPath: String
    ) throws -> XcodeContainer? {
        guard case .xcode = projectType else { return nil }
        let (workspace, project) = Self.containerFlags(cli: cli, fileValues: fileValues)
        return try XcodeContainerLocator.locate(
            in: URL(fileURLWithPath: projectPath), workspace: workspace, project: project, fileSystem: fileSystem)
    }

    private func hasSPMPackage(at projectPath: String) -> Bool {
        let packageURL = URL(fileURLWithPath: projectPath)
            .appendingPathComponent("Package.swift")
        return fileSystem.fileExists(packageURL.path)
    }

    private func resolvedTimeout(
        cli: ParsedArguments, fileValues: [String: String], projectType: ProjectType
    ) throws -> Double {
        let fileTimeout = try positiveNumber(fileValues["timeout"], key: "timeout")
        if let timeout = cli.build.timeout ?? fileTimeout { return timeout }

        return switch projectType {
        case .xcode: RunnerConfiguration.defaultXcodeTimeout
        case .spm: RunnerConfiguration.defaultSPMTimeout
        }
    }

    private func resolvedTimeoutFactor(cli: ParsedArguments, fileValues: [String: String]) throws -> Double {
        let fileFactor = try number(fileValues["timeout-factor"], key: "timeout-factor", as: Double.self)
        let factor = cli.build.timeoutFactor ?? fileFactor ?? RunnerConfiguration.defaultTimeoutFactor
        guard factor.isFinite, factor >= 0 else {
            throw UsageError(message: "timeout-factor in \(Self.fileName) must be a finite number >= 0")
        }
        return factor
    }

    private func resolvedBuildTimeout(cli: ParsedArguments, fileValues: [String: String]) throws -> Double {
        let fileBuildTimeout = try positiveNumber(fileValues["build-timeout"], key: "build-timeout")
        if let buildTimeout = cli.build.buildTimeout ?? fileBuildTimeout { return buildTimeout }
        return RunnerConfiguration.defaultBuildTimeout
    }

    private func resolvedConcurrency(cli: ParsedArguments, fileValues: [String: String]) throws -> Int {
        let fileConcurrency = try number(fileValues["concurrency"], key: "concurrency", as: Int.self)
        if let concurrency = cli.build.concurrency {
            guard concurrency >= 1 else { throw UsageError(message: "--concurrency must be >= 1") }
            return concurrency
        }
        if let concurrency = fileConcurrency {
            guard concurrency >= 1 else {
                throw UsageError(message: "concurrency in \(Self.fileName) must be >= 1")
            }
            return concurrency
        }
        return RunnerConfiguration.defaultConcurrency
    }

    private func resolvedReporting(
        cli: ParsedArguments, fileValues: [String: String]
    ) throws -> RunnerConfiguration.ReportingOptions {
        .init(
            outputs: ReportFormat.allCases.reduce(into: [:]) { outputs, format in
                outputs[format] = cli.reporting.outputs[format] ?? fileValues[format.fileKey]
            },
            keepLogsPath: cli.reporting.keepLogsPath ?? fileValues["keep-logs"],
            quiet: try cli.reporting.quiet || flag(fileValues["quiet"], key: "quiet"),
            timing: try cli.reporting.timing || flag(fileValues["timing"], key: "timing"),
            diagnostics: try (cli.reporting.diagnostics ?? fileValues["diagnostics"]).map(diagnosticsStyle)
        )
    }

    private func diagnosticsStyle(_ raw: String) throws -> DiagnosticsStyle {
        guard let style = DiagnosticsStyle(rawValue: raw) else {
            throw UsageError(message: DiagnosticsStyle.usage)
        }
        return style
    }

    private func rejectEmptyValues(in fileValues: [String: String]) throws {
        for key in fileValues.keys.sorted() where fileValues[key]?.isEmpty == true && Self.fileKeys.contains(key) {
            throw UsageError(message: "\(key) in \(Self.fileName) must \(Self.expectation(ofEmpty: key))")
        }
    }

    private static func expectation(ofEmpty key: String) -> String {
        if numericKeys.contains(key) { return "be a number" }
        if booleanKeys.contains(key) { return "be true or false" }
        return "have a value"
    }

    private func validateFileValues(_ fileValues: [String: String]) throws {
        for key in Self.booleanKeys.sorted() { _ = try flag(fileValues[key], key: key) }
        if let raw = fileValues["testing-framework"] { _ = try testingFramework(raw) }
        if let raw = fileValues["operator-tier"] { _ = try operatorTier(raw) }
        if let raw = fileValues["diagnostics"] { _ = try diagnosticsStyle(raw) }
        try requireNoReserved(resolveList(cli: [], keys: ["xcodebuild-args"], from: fileValues))
    }

    private func warnAboutUnknownKeys(in fileValues: [String: String]) {
        for key in fileValues.keys.sorted() where !Self.fileKeys.contains(key) {
            warn("Warning: unknown key '\(key)' in \(Self.fileName) is ignored")
        }
    }

    private func resolvedTestingFramework(cli: ParsedArguments, fileValues: [String: String]) throws -> TestingFramework
    {
        let raw = cli.build.testingFramework ?? fileValues["testing-framework"]

        guard let raw else {
            return .swiftTesting
        }

        return try testingFramework(raw)
    }

    private func testingFramework(_ raw: String) throws -> TestingFramework {
        guard let framework = TestingFramework(rawValue: raw) else {
            throw UsageError(message: "--testing-framework must be 'xctest' or 'swift-testing'")
        }

        return framework
    }

    private func resolveOperators(cli: ParsedArguments, fileValues: [String: String]) throws -> [String] {
        let explicit = resolveList(cli: cli.filter.operators, keys: ["operators"], from: fileValues)
        if !explicit.isEmpty {
            return explicit
        }

        let tier = try resolvedOperatorTier(cli: cli, fileValues: fileValues)
        let fileDisabled = resolveList(cli: [], keys: ["disabled-mutators"], from: fileValues)
        let disabled = Set(cli.filter.disabledMutators + fileDisabled)

        let enabled = OperatorRegistry.operatorNames(upTo: tier).filter { !disabled.contains($0) }
        guard !enabled.isEmpty else {
            throw UsageError(
                message: "the disabled mutators leave no operator of the '\(tier.rawValue)' tier to run; "
                    + "enable one or choose a larger --operator-tier"
            )
        }

        return enabled
    }

    private func resolvedOperatorTier(cli: ParsedArguments, fileValues: [String: String]) throws -> OperatorTier {
        guard let raw = cli.filter.operatorTier ?? fileValues["operator-tier"] else {
            return .standard
        }

        return try operatorTier(raw)
    }

    private func operatorTier(_ raw: String) throws -> OperatorTier {
        if raw == "conservative" {
            throw UsageError(message: OperatorTier.mergedConservative)
        }
        guard let tier = OperatorTier(rawValue: raw) else {
            throw UsageError(message: OperatorTier.usage)
        }

        return tier
    }

    private func resolveGate(
        cli: ParsedArguments.GateOptions,
        fileValues: [String: String],
        projectPath: String
    ) throws -> RunnerConfiguration.GateOptions {
        let fileMinScore = try number(fileValues["min-score"], key: "min-score", as: Double.self)
        let fileMaxScoreDrop = try number(fileValues["max-score-drop"], key: "max-score-drop", as: Double.self)
        let fileMaxNewSurvivors = try number(fileValues["max-new-survivors"], key: "max-new-survivors", as: Int.self)
        let fileMaxIntegrityWarnings = try number(
            fileValues["max-integrity-warnings"], key: "max-integrity-warnings", as: Int.self
        )
        let fileMaxInconclusive = try number(fileValues["max-inconclusive"], key: "max-inconclusive", as: Int.self)
        let policy = GatePolicy(
            minScore: cli.minScore ?? fileMinScore,
            maxScoreDrop: cli.maxScoreDrop ?? fileMaxScoreDrop,
            maxNewSurvivors: cli.maxNewSurvivors ?? fileMaxNewSurvivors,
            maxIntegrityWarnings: cli.maxIntegrityWarnings ?? fileMaxIntegrityWarnings,
            maxInconclusive: cli.maxInconclusive ?? fileMaxInconclusive
        )
        let baseline = (cli.baseline ?? fileValues["baseline"]).map { projectRelative($0, in: projectPath) }

        if let minScore = policy.minScore, !(0 ... 100).contains(minScore) {
            throw UsageError(message: "--min-score must be between 0 and 100")
        }
        if let maxScoreDrop = policy.maxScoreDrop, maxScoreDrop < 0 {
            throw UsageError(message: "--max-score-drop must be a number >= 0")
        }
        if let maxNewSurvivors = policy.maxNewSurvivors, maxNewSurvivors < 0 {
            throw UsageError(message: "--max-new-survivors must be >= 0")
        }
        if let maxIntegrityWarnings = policy.maxIntegrityWarnings, maxIntegrityWarnings < 0 {
            throw UsageError(message: "--max-integrity-warnings must be >= 0")
        }
        if let maxInconclusive = policy.maxInconclusive, maxInconclusive < 0 {
            throw UsageError(message: "--max-inconclusive must be >= 0")
        }
        if baseline == nil, policy.maxScoreDrop != nil || policy.maxNewSurvivors != nil {
            throw UsageError(message: "--max-score-drop and --max-new-survivors need --baseline")
        }
        if let baseline, !fileSystem.fileExists(baseline) {
            throw UsageError(message: "baseline '\(baseline)' does not exist; write one with --write-baseline")
        }

        return RunnerConfiguration.GateOptions(
            policy: policy,
            baselinePath: baseline,
            writeBaselinePath: cli.writeBaseline.map { projectRelative($0, in: projectPath) }
        )
    }

    private func number<Value: LosslessStringConvertible>(
        _ raw: String?,
        key: String,
        as _: Value.Type
    ) throws -> Value? {
        guard let raw else { return nil }
        guard let value = Value(raw) else {
            throw UsageError(message: "\(key) in \(Self.fileName) must be a number")
        }
        return value
    }

    private func positiveNumber(_ raw: String?, key: String) throws -> Double? {
        guard let value = try number(raw, key: key, as: Double.self) else { return nil }
        guard value > 0 else {
            throw UsageError(message: "\(key) in \(Self.fileName) must be a positive number")
        }
        return value
    }

    private func flag(_ raw: String?, key: String) throws -> Bool {
        guard let raw else { return false }
        switch raw.lowercased() {
        case "true", "yes", "on": return true
        case "false", "no", "off": return false
        default: throw UsageError(message: "\(key) in \(Self.fileName) must be true or false")
        }
    }

    private func projectRelative(_ path: String, in projectPath: String) -> String {
        guard !path.hasPrefix("/") else { return path }
        return URL(fileURLWithPath: projectPath).appendingPathComponent(path).standardizedFileURL.path
    }

    private func resolveTestLauncher(
        cli: ParsedArguments, fileValues: [String: String], projectType: ProjectType, projectPath: String
    ) throws -> String? {
        guard let launcher = cli.build.testLauncher ?? fileValues["test-launcher"] else { return nil }

        guard case .spm = projectType else {
            throw UsageError(message: "--test-launcher applies to SwiftPM packages only")
        }

        return projectRelative(launcher, in: projectPath)
    }

    private func resolveXcodebuildArguments(
        cli: ParsedArguments, fileValues: [String: String], projectType: ProjectType
    ) throws -> [String] {
        let arguments = resolveList(cli: cli.build.xcodebuildArguments, keys: ["xcodebuild-args"], from: fileValues)
        guard !arguments.isEmpty else { return [] }

        guard case .xcode = projectType else {
            throw UsageError(message: "--xcodebuild-arg applies to Xcode projects only")
        }

        try requireNoReserved(arguments)

        return arguments
    }

    private func requireNoReserved(_ arguments: [String]) throws {
        if let reserved = arguments.first(where: Self.reservedXcodebuildArguments.contains) {
            throw UsageError(
                message: "--xcodebuild-arg cannot pass \(reserved): swift-mutation-testing sets it on every call itself"
            )
        }
    }

    private func resolvedFilter(
        cli: ParsedArguments, fileValues: [String: String]
    ) throws -> RunnerConfiguration.FilterOptions {
        .init(
            sourcesPath: cli.filter.sourcesPath ?? fileValues["sources-path"],
            excludePatterns: resolveList(
                cli: cli.filter.excludePatterns, keys: ["exclude", "exclude-patterns"], from: fileValues
            ),
            includePatterns: resolveList(cli: cli.filter.includePatterns, keys: ["include"], from: fileValues),
            excludeCalls: resolveList(cli: cli.filter.excludeCalls, keys: ["exclude-calls"], from: fileValues),
            operators: try resolveOperators(cli: cli, fileValues: fileValues)
        )
    }

    private func resolveList(cli: [String], keys: [String], from fileValues: [String: String]) -> [String] {
        guard cli.isEmpty else { return cli }
        for key in keys {
            if let raw = fileValues[key] {
                return
                    raw
                    .components(separatedBy: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }
        }
        return []
    }
}
