import Foundation

enum ToolRequests {
    static let noTestDiagnostics = ["-collect-test-diagnostics", "never"]
    static let skipPackageValidation = ["-skipPackagePluginValidation", "-skipMacroValidation"]
    static let noIndexStore = ["COMPILER_INDEX_STORE_ENABLE=NO"]

    #if os(macOS)
        static let noSPMIndexStore = ["--disable-index-store"]
    #else
        static let noSPMIndexStore: [String] = []
    #endif

    static func swiftBuildTests(in sandbox: Sandbox, timeout: Double) -> ProcessRequest {
        request("/usr/bin/swift", ["build", "--build-tests"] + noSPMIndexStore, in: sandbox, timeout: timeout)
    }

    static func swiftTest(
        in sandbox: Sandbox, filter: String?, environment: [String: String], timeout: Double
    ) -> ProcessRequest {
        let filterArguments = filter.map { ["--filter", $0] } ?? []
        return request(
            "/usr/bin/swift", ["test", "--skip-build"] + filterArguments, in: sandbox, environment: environment,
            timeout: timeout
        )
    }

    static func buildForTesting(
        in sandbox: Sandbox, scheme: String, destination: String, arguments extraArguments: [String], timeout: Double
    ) -> ProcessRequest {
        let arguments =
            [
                "build-for-testing",
                "-scheme", scheme,
                "-destination", destination,
                "-derivedDataPath", derivedDataPath(in: sandbox),
            ] + skipPackageValidation + noIndexStore
        return xcodebuild(arguments + extraArguments, in: sandbox, timeout: timeout)
    }

    static func xcodebuild(
        _ arguments: [String], in sandbox: Sandbox, environment: [String: String] = [:], timeout: Double
    ) -> ProcessRequest {
        request("/usr/bin/xcodebuild", arguments, in: sandbox, environment: environment, timeout: timeout)
    }

    static func derivedDataPath(in sandbox: Sandbox) -> String {
        sandbox.rootURL.appendingPathComponent(".xmr-derived-data").path
    }

    static func testPlan(in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: testPlanFlag), arguments.indices.contains(index + 1) else {
            return nil
        }
        return arguments[index + 1]
    }

    static func withoutTestPlan(_ arguments: [String]) -> [String] {
        guard let index = arguments.firstIndex(of: testPlanFlag) else { return arguments }
        var kept = arguments
        kept.removeSubrange(index ..< min(index + 2, kept.endIndex))
        return kept
    }

    // MARK: - Private

    private static let testPlanFlag = "-testPlan"

    private static func request(
        _ executable: String, _ arguments: [String], in sandbox: Sandbox, environment: [String: String] = [:],
        timeout: Double
    ) -> ProcessRequest {
        ProcessRequest(
            executableURL: URL(fileURLWithPath: executable),
            arguments: arguments,
            environment: nil,
            additionalEnvironment: environment,
            workingDirectoryURL: sandbox.rootURL,
            timeout: timeout
        )
    }
}
