import Foundation

enum TestProductLayout: Sendable, Equatable {
    case bundle
    case executable

    init(of url: URL) {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        self = exists && !isDirectory.boolValue ? .executable : .bundle
    }
}

struct XCTestIdentifier {
    let scope: Substring
    let module: Substring
    let type: Substring
    let method: Substring

    init?(_ id: String) {
        guard let slash = id.firstIndex(of: "/"), slash != id.startIndex, id.index(after: slash) < id.endIndex
        else { return nil }
        scope = id[..<slash]
        method = id[id.index(after: slash)...]
        module = scope.prefix { $0 != "." }
        if let dot = scope.lastIndex(of: ".") {
            type = scope[scope.index(after: dot)...]
        } else {
            type = scope
        }
    }

    var unqualified: String { "\(type)/\(method)" }

    func matches(_ filter: String) -> Bool {
        scope == filter || module == filter || type == filter
    }
}

struct TestBundle: Sendable, Equatable {
    static let allLibraries: Set<TestingFramework> = [.xctest, .swiftTesting]

    let url: URL
    var libraries: Set<TestingFramework>
    let layout: TestProductLayout
    var xctestListing: [String]?

    init(url: URL, libraries: Set<TestingFramework>, xctestListing: [String]? = nil) {
        self.url = url
        self.libraries = libraries
        self.layout = TestProductLayout(of: url)
        self.xctestListing = xctestListing
    }

    var name: String {
        url.deletingPathExtension().lastPathComponent
    }

    static func tests(_ reaching: [TestReference]?, in name: String, among names: Set<String>) -> [TestReference]? {
        reaching?.filter { $0.module == name || !names.contains($0.module ?? "") }
    }
}
