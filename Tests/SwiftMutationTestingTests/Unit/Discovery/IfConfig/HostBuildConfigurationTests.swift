import SwiftIfConfig
import SwiftParser
import SwiftSyntax
import Testing

@testable import SwiftMutationTesting

@Suite("HostBuildConfiguration")
struct HostBuildConfigurationTests {

    private static let runsOnLinux: Bool = {
        #if os(Linux)
            true
        #else
            false
        #endif
    }()

    @Test("Given os(Linux) and os(macOS), when asked, then exactly the host's is active")
    func theHostOperatingSystemIsActive() {
        let host = HostBuildConfiguration()

        #expect(host.isActiveTargetOS(name: "Linux") == Self.runsOnLinux)
        #expect(host.isActiveTargetOS(name: "macOS") == !Self.runsOnLinux)
        #expect(!host.isActiveTargetOS(name: "Windows"))
    }

    @Test("Given the runtime and object format, when asked, then they are the host's")
    func theRuntimeAndObjectFormatAreTheHosts() {
        let host = HostBuildConfiguration()

        #expect(host.isActiveTargetRuntime(name: "_ObjC") == !Self.runsOnLinux)
        #expect(host.isActiveTargetRuntime(name: "_Native") == Self.runsOnLinux)
        #expect(host.isActiveTargetObjectFormat(name: "MachO") == !Self.runsOnLinux)
        #expect(host.isActiveTargetObjectFormat(name: "ELF") == Self.runsOnLinux)
    }

    @Test("Given the C libraries, when canImport is asked, then Glibc and Darwin answer for the host")
    func theCLibrariesAreDecidedForTheHost() throws {
        let host = HostBuildConfiguration()

        #expect(try canImport("Glibc", in: host) == Self.runsOnLinux)
        #expect(try canImport("Darwin", in: host) == !Self.runsOnLinux)
        #expect(try canImport("Foundation", in: host))
        #expect(try !canImport("WinSDK", in: host))
    }

    @Test("Given an #if os(Linux) with an else, when the regions are configured, then the host's clause is active")
    func anOperatingSystemConditionIsEvaluatedLikeTheCompiler() {
        let syntax = Parser.parse(source: "#if os(Linux)\nlet a = 1\n#else\nlet b = 2\n#endif\n")

        let states = syntax.configuredRegions(in: HostBuildConfiguration()).map(\.1)

        #expect(states == (Self.runsOnLinux ? [.active, .inactive] : [.inactive, .active]))
    }

    private func canImport(_ module: String, in host: HostBuildConfiguration) throws -> Bool {
        try host.canImport(importPath: [(TokenSyntax.identifier(module), module)], version: .unversioned)
    }
}
