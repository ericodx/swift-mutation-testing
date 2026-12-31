import Foundation

struct BaselineScope: Sendable, Codable, Equatable {
    let operators: [String]
    let sourcesPath: String
    let excludePatterns: [String]
    let excludeCalls: [String]
    let includePatterns: [String]

    init(
        operators: [String], sourcesPath: String, excludePatterns: [String], excludeCalls: [String] = [],
        includePatterns: [String] = []
    ) {
        self.operators = operators.sorted()
        self.sourcesPath = sourcesPath
        self.excludePatterns = excludePatterns.sorted()
        self.excludeCalls = excludeCalls.sorted()
        self.includePatterns = includePatterns.sorted()
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            operators: try container.decode([String].self, forKey: .operators),
            sourcesPath: try container.decode(String.self, forKey: .sourcesPath),
            excludePatterns: try container.decode([String].self, forKey: .excludePatterns),
            excludeCalls: try container.decodeIfPresent([String].self, forKey: .excludeCalls) ?? [],
            includePatterns: try container.decodeIfPresent([String].self, forKey: .includePatterns) ?? []
        )
    }

    init(configuration: RunnerConfiguration) {
        let operators = configuration.filter.operators
        let root = CanonicalPath.make(for: configuration.projectPath)
        let sourcesPath = CanonicalPath.make(
            for: URL(fileURLWithPath: configuration.filter.sourcesPath ?? configuration.projectPath)
                .standardizedFileURL.path
        )

        self.init(
            operators: operators.isEmpty ? OperatorRegistry.allOperatorNames : operators,
            sourcesPath: sourcesPath == root ? "." : ProjectRelativePath.make(for: sourcesPath, in: root),
            excludePatterns: configuration.filter.excludePatterns,
            excludeCalls: configuration.filter.excludeCalls,
            includePatterns: configuration.filter.includePatterns
        )
    }

    func differences(from other: BaselineScope) -> [String] {
        var differences: [String] = []
        if operators != other.operators {
            differences.append("operators: \(other.operators.joined(separator: ", ")) → \(describe(operators))")
        }
        if sourcesPath != other.sourcesPath {
            differences.append("sources path: \(other.sourcesPath) → \(sourcesPath)")
        }
        if excludePatterns != other.excludePatterns {
            differences.append(
                "exclude patterns: \(describe(other.excludePatterns)) → \(describe(excludePatterns))"
            )
        }
        if includePatterns != other.includePatterns {
            differences.append(
                "include patterns: \(describe(other.includePatterns)) → \(describe(includePatterns))"
            )
        }
        if excludeCalls != other.excludeCalls {
            differences.append("excluded calls: \(describe(other.excludeCalls)) → \(describe(excludeCalls))")
        }
        return differences
    }

    private func describe(_ list: [String]) -> String {
        list.isEmpty ? "none" : list.joined(separator: ", ")
    }
}
