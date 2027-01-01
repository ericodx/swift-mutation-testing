import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("TestBundleInvocation")
struct TestBundleInvocationTests {

    @Test("Given no built bundle, when looked up, then none is found")
    func findsNoBundleInAnEmptySandbox() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        #expect(TestBundleInvocation.bundleURLs(in: Sandbox(rootURL: dir)).isEmpty)
    }

    @Test("Given a built bundle, when looked up, then it is found")
    func findsTheBundle() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let products = dir.appendingPathComponent(TestBundleInvocation.productsDirectory)
        try FileManager.default.createDirectory(
            at: products.appendingPathComponent("PkgTests.xctest"),
            withIntermediateDirectories: true
        )

        let found = TestBundleInvocation.bundleURLs(in: Sandbox(rootURL: dir))

        #expect(found.map(\.lastPathComponent) == ["PkgTests.xctest"])
    }

    @Test("Given several built bundles, when looked up, then they are listed in name order and nothing else is")
    func listsEveryBundleInNameOrder() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let products = dir.appendingPathComponent(TestBundleInvocation.productsDirectory)
        for name in ["ZTests.xctest", "ATests.xctest", "libCore.dylib", "MTests.xctest"] {
            try FileManager.default.createDirectory(
                at: products.appendingPathComponent(name), withIntermediateDirectories: true
            )
        }

        let found = TestBundleInvocation.bundleURLs(in: Sandbox(rootURL: dir))

        #expect(found.map(\.lastPathComponent) == ["ATests.xctest", "MTests.xctest", "ZTests.xctest"])
    }

    @Test("Given an activation file, when requests are built, then every test process is told where to write it")
    func everyRequestCarriesTheActivationFile() throws {
        let invocation = TestBundleInvocation(
            bundleURL: URL(fileURLWithPath: "/sandbox/.build/out/Products/Debug/PkgTests.xctest"),
            framework: .swiftTesting
        )

        let requests = invocation.requests(
            filter: nil, mutantID: "m0", workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30,
            options: TestBundleInvocation.Options(activationFile: "/sandbox/.xmr-activation/m0-1")
        )

        #expect(requests.count == 2)
        #expect(
            requests.allSatisfy {
                $0.additionalEnvironment[ActivationMarker.environmentVariable] == "/sandbox/.xmr-activation/m0-1"
                    && $0.additionalEnvironment["__SWIFT_MUTATION_TESTING_ACTIVE"] == "m0"
            }
        )
    }

    @Test("Given no activation file, when requests are built, then the variable is not set")
    func withoutAnActivationFileTheVariableIsAbsent() {
        let environment = TestBundleInvocation.environment(mutantID: "m0", activationFile: nil)

        #expect(environment == ["__SWIFT_MUTATION_TESTING_ACTIVE": "m0"])
    }

    @Test("Given XCTest, when a request is built, then xctest runs the bundle with the mutant selected")
    func xctestRunsTheBundle() throws {
        let invocation = TestBundleInvocation(
            bundleURL: URL(fileURLWithPath: "/sandbox/.build/out/Products/Debug/PkgTests.xctest"),
            framework: .xctest
        )

        let request = try #require(
            invocation.requests(
                filter: nil,
                mutantID: "swift-mutation-testing_3",
                workingDirectory: URL(fileURLWithPath: "/sandbox"),
                timeout: 30
            ).first
        )

        #expect(request.executableURL.lastPathComponent == "xcrun")
        #expect(request.arguments.first == "xctest")
        #expect(request.arguments.last == "/sandbox/.build/out/Products/Debug/PkgTests.xctest")
        #expect(request.additionalEnvironment["__SWIFT_MUTATION_TESTING_ACTIVE"] == "swift-mutation-testing_3")
    }

    @Test("Given a launcher, when a Swift Testing request is built, then the launcher runs env with the loader paths")
    func theLauncherStartsSwiftTesting() throws {
        let bundle = URL(fileURLWithPath: "/sandbox/.build/out/Products/Debug/PkgTests.xctest")
        let plain = try #require(
            TestBundleInvocation(bundleURL: bundle, framework: .swiftTesting).requests(
                filter: nil, mutantID: "m0", workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30
            ).first
        )

        let request = try #require(
            TestBundleInvocation(bundleURL: bundle, framework: .swiftTesting, launcher: "/project/sandbox.sh").requests(
                filter: nil, mutantID: "m0", workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30
            ).first
        )

        #expect(request.executableURL.path == "/project/sandbox.sh")
        #expect(
            request.arguments == [
                "/usr/bin/env",
                "DYLD_FRAMEWORK_PATH=\(DeveloperToolchain.frameworkSearchPath)",
                "DYLD_LIBRARY_PATH=\(DeveloperToolchain.librariesPath)",
                plain.executableURL.path,
            ] + plain.arguments
        )
        #expect(request.additionalEnvironment == ["__SWIFT_MUTATION_TESTING_ACTIVE": "m0"])
        #expect(request.timeout == 30)
        #expect(request.workingDirectoryURL.path == "/sandbox")
    }

    @Test("Given a launcher, when an XCTest request is built, then the launcher runs env around xcrun")
    func theLauncherStartsXCTest() throws {
        let bundle = URL(fileURLWithPath: "/sandbox/PkgTests.xctest")

        let request = try #require(
            TestBundleInvocation(bundleURL: bundle, framework: .xctest, launcher: "/project/sandbox.sh").requests(
                filter: nil, mutantID: "m0", workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30
            ).first
        )

        #expect(request.executableURL.path == "/project/sandbox.sh")
        #expect(request.arguments == ["/usr/bin/env", "/usr/bin/xcrun", "xctest", "/sandbox/PkgTests.xctest"])
        #expect(request.additionalEnvironment["__SWIFT_MUTATION_TESTING_ACTIVE"] == "m0")
    }

    @Test("Given a launcher and a stop rule, when a request is built, then the launched request keeps the rule")
    func theLauncherKeepsTheStopRule() throws {
        let request = try #require(
            TestBundleInvocation(
                bundleURL: URL(fileURLWithPath: "/sandbox/PkgTests.xctest"), framework: .swiftTesting,
                launcher: "/project/sandbox.sh"
            ).requests(
                filter: nil, mutantID: "m0", workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30,
                options: TestBundleInvocation.Options(stoppingAtFirstFailure: true)
            ).first
        )

        #expect(request.stopRule != nil)
    }

    @Test("Given XCTest and a filter, when a request is built, then it is passed as -XCTest")
    func xctestPassesTheFilter() throws {
        let invocation = TestBundleInvocation(
            bundleURL: URL(fileURLWithPath: "/sandbox/PkgTests.xctest"),
            framework: .xctest
        )

        let request = try #require(
            invocation.requests(
                filter: "PkgTests", mutantID: "m0",
                workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30
            ).first
        )

        #expect(request.arguments.contains("-XCTest"))
        #expect(request.arguments.contains("PkgTests"))
    }

    @Test("Given Swift Testing, when a request is built, then the helper runs the bundle's executable")
    func swiftTestingUsesTheHelper() throws {
        let invocation = TestBundleInvocation(
            bundleURL: URL(fileURLWithPath: "/sandbox/PkgTests.xctest"),
            framework: .swiftTesting
        )

        let request = try #require(
            invocation.requests(
                filter: "PkgTests", mutantID: "m0",
                workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30
            ).first
        )

        #expect(request.executableURL.lastPathComponent == "swiftpm-testing-helper")
        #expect(request.arguments.contains("--test-bundle-path"))
        #expect(request.arguments.contains("/sandbox/PkgTests.xctest/Contents/MacOS/PkgTests"))
        #expect(request.arguments.contains("swift-testing"))
        #expect(request.arguments.contains("--filter"))
    }

    @Test("Given Swift Testing, when a request is built, then the developer library paths are set")
    func swiftTestingSuppliesLibraryPaths() throws {
        let invocation = TestBundleInvocation(
            bundleURL: URL(fileURLWithPath: "/sandbox/PkgTests.xctest"),
            framework: .swiftTesting
        )

        let request = try #require(
            invocation.requests(
                filter: nil, mutantID: "m0",
                workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30
            ).first
        )

        #expect(request.additionalEnvironment["DYLD_FRAMEWORK_PATH"]?.hasSuffix("Library/PrivateFrameworks") == true)
        #expect(request.additionalEnvironment["DYLD_FRAMEWORK_PATH"]?.contains("Library/Frameworks:") == true)
        #expect(request.additionalEnvironment["DYLD_LIBRARY_PATH"]?.hasSuffix("Developer/usr/lib") == true)
    }

    @Test("Given either framework, when requests are built, then both testing libraries are run")
    func runsBothTestingLibraries() {
        for framework in [TestingFramework.xctest, .swiftTesting] {
            let requests = TestBundleInvocation(
                bundleURL: URL(fileURLWithPath: "/sandbox/PkgTests.xctest"),
                framework: framework
            ).requests(
                filter: nil, mutantID: "m0",
                workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30
            )

            #expect(requests.count == 2, "\(framework) should still run both libraries")
            #expect(requests.contains { $0.executableURL.lastPathComponent == "xcrun" })
            #expect(requests.contains { $0.executableURL.lastPathComponent == "swiftpm-testing-helper" })
        }
    }

    @Test("Given the selected Xcode, when the toolchain is resolved, then the helper exists", .macOSOnly)
    func toolchainPathsResolveOnThisMachine() {
        #expect(!DeveloperToolchain.developerPath.isEmpty)
        #expect(FileManager.default.fileExists(atPath: DeveloperToolchain.testingHelperPath))
        #expect(FileManager.default.fileExists(atPath: DeveloperToolchain.frameworksPath))
        #expect(FileManager.default.fileExists(atPath: DeveloperToolchain.privateFrameworksPath))
        #expect(FileManager.default.fileExists(atPath: DeveloperToolchain.librariesPath))
    }

    // MARK: - Library selection

    @Test(
        "Given a subset of libraries, when requests are built, then only those libraries are run",
        arguments: [
            (Set<TestingFramework>([.swiftTesting]), ["--test-bundle-path"]),
            (Set<TestingFramework>([.xctest]), ["xctest"]),
            (Set<TestingFramework>([.xctest, .swiftTesting]), ["--test-bundle-path", "xctest"]),
        ]
    )
    func onlyRequestedLibrariesAreRun(libraries: Set<TestingFramework>, firstArguments: [String]) {
        let requests = TestBundleInvocation(
            bundleURL: URL(fileURLWithPath: "/sandbox/.build/out/Products/Debug/PkgTests.xctest"),
            framework: .swiftTesting
        ).requests(
            filter: nil, mutantID: "m0", workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30,
            options: TestBundleInvocation.Options(libraries: libraries)
        )

        #expect(requests.map { $0.arguments.first } == firstArguments)
    }

    @Test(
        "Given a run's exit code and output, when asked whether it found no tests, then both signals are recognised",
        arguments: [
            (Int32(69), "", true),
            (Int32(0), "Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.001) seconds", true),
            (Int32(0), "Executed 4 tests, with 0 failures (0 unexpected) in 0.001 (0.002) seconds", false),
            (Int32(1), "", false),
        ]
    )
    func recognisesARunThatFoundNoTests(exitCode: Int32, output: String, expected: Bool) {
        #expect(TestBundleInvocation.reportsNoTests(exitCode: exitCode, output: output) == expected)
    }

    @Test("Given xcode-select cannot be run, when the developer path is resolved, then it is empty")
    func anUnrunnableXcodeSelectYieldsAnEmptyPath() {
        let path = DeveloperToolchain.resolveDeveloperPath(running: URL(fileURLWithPath: "/does/not/exist"))

        #expect(path == "")
    }

    @Test("Given xcode-select prints bytes that are not text, when the path is resolved, then it is empty")
    func anXcodeSelectThatPrintsNoTextYieldsAnEmptyPath() {
        let path = DeveloperToolchain.resolveDeveloperPath(
            running: URL(fileURLWithPath: "/usr/bin/printf"), arguments: ["\\377"]
        )

        #expect(path == "")
    }

    @Test("Given the real xcode-select, when the path is resolved, then it is the one the toolchain uses", .macOSOnly)
    func theRealXcodeSelectYieldsTheToolchainPath() {
        let path = DeveloperToolchain.resolveDeveloperPath()

        #expect(!path.isEmpty)
        #expect(path == DeveloperToolchain.developerPath)
    }

    @Test("Given a test bundle, when requests are built, then each stops at the first test failure")
    func requestsStopAtTheFirstFailure() {
        let requests = TestBundleInvocation(
            bundleURL: URL(fileURLWithPath: "/sandbox/.build/out/Products/Debug/PkgTests.xctest"),
            framework: .swiftTesting
        ).requests(filter: nil, mutantID: "m0", workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30)

        #expect(requests.count == 2)
        #expect(requests.allSatisfy { $0.stopRule == .firstTestFailure })
    }
}
