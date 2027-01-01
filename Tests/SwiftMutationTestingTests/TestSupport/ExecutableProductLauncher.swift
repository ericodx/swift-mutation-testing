import Foundation

@testable import SwiftMutationTesting

actor ExecutableProductLauncher: ProcessLaunching {
    static let product = "PkgPackageTests"

    private let listing: [String]?
    private let xctest: (exitCode: Int32, output: String)
    private let swiftTesting: (exitCode: Int32, output: String)
    private(set) var requests: [ProcessRequest] = []

    init(
        listing: [String]? = ["Pkg.AddTests/testAdd", "Pkg.AddTests/testMore"],
        xctest: (exitCode: Int32, output: String) = (0, "Executed 2 tests, with 0 failures (0 unexpected)"),
        swiftTesting: (exitCode: Int32, output: String) = (TestBundleInvocation.noTestsExitCode, "")
    ) {
        self.listing = listing
        self.xctest = xctest
        self.swiftTesting = swiftTesting
    }

    @discardableResult
    static func createProduct(in root: URL, contents: String = "") throws -> URL {
        let products = root.appendingPathComponent(TestBundleInvocation.productsDirectory)
        try FileManager.default.createDirectory(at: products, withIntermediateDirectories: true)
        let url = products.appendingPathComponent("\(product).xctest")
        try contents.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    var listings: [ProcessRequest] { requests.filter { $0.arguments == ["-l"] } }
    var xctestRuns: [ProcessRequest] {
        requests.filter { $0.arguments != ["-l"] && !$0.arguments.contains("--testing-library") }
    }
    var swiftTestingRuns: [ProcessRequest] { requests.filter { $0.arguments.contains("--testing-library") } }

    func launch(
        executableURL: URL, arguments: [String], workingDirectoryURL: URL, timeout: Double
    ) async throws -> Int32 {
        0
    }

    func launchCapturing(_ request: ProcessRequest) async throws -> (exitCode: Int32, output: String) {
        request.recordActivation()
        if request.arguments.first == "build" {
            try Self.createProduct(in: request.workingDirectoryURL)
            return (0, "")
        }
        guard request.executableURL.lastPathComponent == "\(Self.product).xctest" else { return (0, "") }
        requests.append(request)
        if request.arguments == ["-l"] {
            guard let listing else { return (1, "") }
            return (0, "Listing \(listing.count) tests in debug.xctest:\n\n" + listing.joined(separator: "\n") + "\n")
        }
        return request.arguments.contains("--testing-library") ? swiftTesting : xctest
    }
}
