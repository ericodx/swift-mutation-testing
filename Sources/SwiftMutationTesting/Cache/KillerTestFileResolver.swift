import Foundation

struct KillerTestFileResolver: Sendable {

    init(
        testFilePaths: [String],
        projectPath: String,
        read: (String) -> String? = { try? String(contentsOfFile: $0, encoding: .utf8) }
    ) {
        self.testFilePaths = testFilePaths
        self.projectPath = projectPath

        var functions = FilesByName()
        var titles = FilesByName()
        for path in testFilePaths {
            guard let content = read(path) else { continue }
            for name in Self.declaredFunctions(in: content) {
                functions.add(name, in: path)
            }
            for title in Self.testTitles(in: content) {
                titles.add(title, in: path)
            }
        }
        fileByFunction = functions
        fileByTitle = titles
    }

    /// Each name with the one file that declares it; a name two files declare names no file, so a verdict it killed
    /// is retested when any test file changes instead of when the wrong one does.
    private struct FilesByName: Sendable {
        private var files: [String: String] = [:]
        private var ambiguous: Set<String> = []

        mutating func add(_ name: String, in path: String) {
            if let known = files[name], known != path { ambiguous.insert(name) } else { files[name] = path }
        }

        func contains(_ name: String) -> Bool { files[name] != nil }

        subscript(name: String) -> String? { ambiguous.contains(name) ? nil : files[name] }
    }

    let testFilePaths: [String]

    private let projectPath: String
    private let fileByFunction: FilesByName
    private let fileByTitle: FilesByName

    func resolve(testName: String) -> String? {
        guard let path = resolveXCTestClassName(testName) ?? resolveSwiftTestingFunctionName(testName) else {
            return nil
        }

        return ProjectRelativePath.make(for: path, in: projectPath)
    }

    private func resolveXCTestClassName(_ testName: String) -> String? {
        let className: String
        let components = testName.split(separator: ".")
        guard components.count >= 2 else { return nil }

        if components.count == 3 {
            className = String(components[1])
        } else {
            className = String(components[0])
        }

        let fileName = "\(className).swift"
        let matching = testFilePaths.filter { $0.hasSuffix("/\(fileName)") || $0 == fileName }
        return matching.count == 1 ? matching[0] : nil
    }

    private func resolveSwiftTestingFunctionName(_ testName: String) -> String? {
        guard let name = testName.split(separator: "/").last.map(String.init) else { return nil }

        let baseName = name.firstIndex(of: "(").map { String(name[..<$0]) } ?? name
        return fileByFunction.contains(baseName) ? fileByFunction[baseName] : fileByTitle[name]
    }

    static func declaredFunctions(in content: String) -> [String] {
        content.matches(of: /func\s+([A-Za-z_][A-Za-z0-9_]*)\s*[(<]/).map { String($0.output.1) }
    }

    static func testTitles(in content: String) -> [String] {
        content.matches(of: /@Test\s*\(\s*"((?:[^"\\]|\\.)*)"/).map { String($0.output.1) }
    }
}
