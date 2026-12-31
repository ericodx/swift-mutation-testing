import Foundation

struct FileDiscoveryStage: Sendable {
    private static let fixedExclusions: [String] = [
        "/Tests/",
        "/Mocks/",
        "/Stubs/",
        "/Fakes/",
        "/TestHelpers/",
        "/TestSupport/",
        "Tests.swift",
        "Mock.swift",
        "Spec.swift",
        "/.build/",
        "/.swift-mutation-testing-derived-data/",
        "/\(CacheStore.directoryName)/",
        "/DerivedData/",
        "/Package.swift",
        "/Package@swift-",
        "/Snippets/",
    ]

    init(warn: @escaping @Sendable (String) -> Void = StandardError.write) {
        self.warn = warn
    }

    func run(input: DiscoveryInput) throws -> [SourceFile] {
        let candidates = try candidates(for: input).filter {
            !isExcluded(path: $0, excludePatterns: input.excludePatterns, projectPath: input.projectPath)
        }
        let included = include(candidates, matching: input.includePatterns, projectPath: input.projectPath)
        return included.compactMap { path in
            (try? String(contentsOf: URL(fileURLWithPath: path), encoding: .utf8))
                .map { SourceFile(path: path, content: $0) }
        }
    }

    // MARK: - Private

    private let warn: @Sendable (String) -> Void

    private func candidates(for input: DiscoveryInput) throws -> [String] {
        let url = URL(fileURLWithPath: input.sourcesPath)

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: input.sourcesPath, isDirectory: &isDirectory) else {
            throw FileDiscoveryError.sourcesPathNotFound(input.sourcesPath)
        }

        if !isDirectory.boolValue {
            guard url.pathExtension == "swift" else {
                throw FileDiscoveryError.sourcesPathNotSwift(input.sourcesPath)
            }
            return [CanonicalPath.make(for: url.path)]
        }

        guard
            let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
        else { throw FileDiscoveryError.sourcesPathNotFound(input.sourcesPath) }

        return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.map(\.path)
    }

    private func include(_ candidates: [String], matching patterns: [String], projectPath: String) -> [String] {
        guard !patterns.isEmpty else { return candidates }
        var unmatched = patterns
        let included = candidates.filter { path in
            let matching = patterns.filter { PathPattern.matches($0, path: path, projectPath: projectPath) }
            unmatched.removeAll(where: matching.contains)
            return !matching.isEmpty
        }
        for pattern in unmatched {
            warn("Warning: --include '\(pattern)' matched no files")
        }
        return included
    }

    private func isExcluded(path: String, excludePatterns: [String], projectPath: String) -> Bool {
        for pattern in Self.fixedExclusions {
            if pattern.hasSuffix(".swift") {
                if path.hasSuffix(pattern) {
                    return true
                }
            } else if path.contains(pattern) {
                return true
            }
        }

        return excludePatterns.contains { PathPattern.matches($0, path: path, projectPath: projectPath) }
    }
}
