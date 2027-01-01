import Foundation
import SwiftIfConfig
import SwiftSyntax

struct HostBuildConfiguration: BuildConfiguration {
    enum ImportError: Error {
        case undecidable(module: String)
    }

    #if os(macOS)
        static let modulesPresent: Set<String> = [
            "Swift", "_Concurrency", "Darwin", "Foundation", "CoreFoundation", "Dispatch", "ObjectiveC", "os", "OSLog",
            "Combine", "Observation", "Synchronization", "System", "Security", "Network", "CryptoKit", "Accelerate",
            "CoreGraphics", "AppKit", "SwiftUI", "Metal", "XCTest", "Testing",
        ]

        static let modulesAbsent: Set<String> = [
            "Glibc", "Musl", "Bionic", "Android", "WinSDK", "CRT", "ucrt", "WASILibc", "UIKit", "WatchKit", "TVUIKit",
            "FoundationEssentials", "FoundationXML", "FoundationNetworking",
        ]

        static let targetOSs: Set<String> = ["macOS", "OSX"]
        static let targetRuntimes: Set<String> = ["_ObjC", "_multithreaded"]
        static let targetObjectFileFormats: Set<String> = ["MachO"]
    #else
        static let modulesPresent: Set<String> = [
            "Swift", "_Concurrency", "Glibc", "Foundation", "FoundationEssentials", "FoundationXML",
            "FoundationNetworking", "CoreFoundation", "Dispatch", "Observation", "Synchronization", "XCTest", "Testing",
        ]

        static let modulesAbsent: Set<String> = [
            "Darwin", "Musl", "Bionic", "Android", "WinSDK", "CRT", "ucrt", "WASILibc", "ObjectiveC", "os", "OSLog",
            "Combine", "System", "Security", "Network", "CryptoKit", "Accelerate", "CoreGraphics", "AppKit", "UIKit",
            "WatchKit", "TVUIKit", "SwiftUI", "Metal",
        ]

        static let targetOSs: Set<String> = ["Linux"]
        static let targetRuntimes: Set<String> = ["_Native", "_multithreaded"]
        static let targetObjectFileFormats: Set<String> = ["ELF"]
    #endif

    private let base: StaticBuildConfiguration

    init(compilerVersion: VersionTuple = Self.hostCompilerVersion) {
        base = StaticBuildConfiguration(
            customConditions: ["DEBUG", "SWIFT_PACKAGE"],
            targetOSs: Self.targetOSs,
            targetArchitectures: [Self.hostArchitecture],
            targetRuntimes: Self.targetRuntimes,
            targetObjectFileFormats: Self.targetObjectFileFormats,
            targetPointerBitWidth: 64,
            targetAtomicBitWidths: [8, 16, 32, 64, 128],
            languageVersion: VersionTuple(6),
            compilerVersion: compilerVersion
        )
    }

    static var hostArchitecture: String {
        #if arch(arm64)
            return "arm64"
        #else
            return "x86_64"
        #endif
    }

    static let hostCompilerVersion: VersionTuple = {
        #if compiler(>=6.4)
            VersionTuple(6, 4)
        #elseif compiler(>=6.3)
            VersionTuple(6, 3)
        #elseif compiler(>=6.2)
            VersionTuple(6, 2)
        #else
            VersionTuple(6, 1)
        #endif
    }()

    func isCustomConditionSet(name: String) -> Bool { base.isCustomConditionSet(name: name) }
    func hasFeature(name: String) -> Bool { base.hasFeature(name: name) }
    func hasAttribute(name: String) -> Bool { base.hasAttribute(name: name) }
    func isActiveTargetOS(name: String) -> Bool { base.isActiveTargetOS(name: name) }
    func isActiveTargetArchitecture(name: String) -> Bool { base.isActiveTargetArchitecture(name: name) }
    func isActiveTargetEnvironment(name: String) -> Bool { base.isActiveTargetEnvironment(name: name) }
    func isActiveTargetRuntime(name: String) -> Bool { base.isActiveTargetRuntime(name: name) }
    func isActiveTargetPointerAuthentication(name: String) -> Bool {
        base.isActiveTargetPointerAuthentication(name: name)
    }
    func isActiveTargetObjectFormat(name: String) -> Bool { base.isActiveTargetObjectFormat(name: name) }
    var targetPointerBitWidth: Int { base.targetPointerBitWidth }
    var targetAtomicBitWidths: [Int] { base.targetAtomicBitWidths }
    var endianness: Endianness { base.endianness }
    var languageVersion: VersionTuple { base.languageVersion }
    var compilerVersion: VersionTuple { base.compilerVersion }

    func canImport(importPath: [(TokenSyntax, String)], version _: CanImportVersion) throws -> Bool {
        let module = importPath.first?.1 ?? ""
        if Self.modulesPresent.contains(module) { return true }
        if Self.modulesAbsent.contains(module) { return false }
        throw ImportError.undecidable(module: module)
    }
}
