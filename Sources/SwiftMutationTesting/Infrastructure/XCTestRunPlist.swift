import Foundation

struct XCTestRunPlist: Sendable, Equatable {
    typealias PlistSerializer = ([String: Any]) throws -> Data

    init?(_ data: Data) {
        guard (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) is [String: Any]
        else { return nil }
        self.data = data
    }

    private let data: Data

    func activating(
        _ mutantID: String,
        activationFile: String? = nil,
        coverageFile: String? = nil,
        serialize: PlistSerializer = {
            try PropertyListSerialization.data(fromPropertyList: $0, format: .xml, options: 0)
        }
    ) -> Data {
        guard var dict = dictionary() else { return data }

        let activation = TestBundleInvocation.environment(
            mutantID: mutantID, activationFile: activationFile, coverageFile: coverageFile
        )

        if var configurations = dict["TestConfigurations"] as? [[String: Any]] {
            for index in configurations.indices {
                if var targets = configurations[index]["TestTargets"] as? [[String: Any]] {
                    for targetIndex in targets.indices {
                        var envVars = targets[targetIndex]["EnvironmentVariables"] as? [String: String] ?? [:]
                        for (key, value) in activation { envVars[key] = value }
                        targets[targetIndex]["EnvironmentVariables"] = envVars
                    }
                    configurations[index]["TestTargets"] = targets
                }
            }
            dict["TestConfigurations"] = configurations
        } else {
            for key in dict.keys where !key.hasPrefix("__") {
                if var targetDict = dict[key] as? [String: Any] {
                    var envVars = targetDict["EnvironmentVariables"] as? [String: String] ?? [:]
                    for (key, value) in activation { envVars[key] = value }
                    targetDict["EnvironmentVariables"] = envVars
                    dict[key] = targetDict
                }
            }
        }

        return (try? serialize(dict)) ?? data
    }

    var testPlanName: String? {
        testPlan?["Name"] as? String
    }

    var isDefaultTestPlan: Bool {
        testPlan?["IsDefault"] as? Bool ?? false
    }

    func targetNames() -> [String: String] {
        guard let dict = dictionary() else { return [:] }

        var targets: [[String: Any]] = []
        if let configurations = dict["TestConfigurations"] as? [[String: Any]] {
            targets = configurations.flatMap { $0["TestTargets"] as? [[String: Any]] ?? [] }
        } else {
            targets = dict.filter { !$0.key.hasPrefix("__") }.compactMap { $0.value as? [String: Any] }
        }

        var names: [String: String] = [:]
        for target in targets {
            guard let blueprint = target["BlueprintName"] as? String else { continue }
            if let module = target["ProductModuleName"] as? String { names[module] = blueprint }
            if let bundlePath = target["TestBundlePath"] as? String {
                names[URL(fileURLWithPath: bundlePath).deletingPathExtension().lastPathComponent] = blueprint
            }
        }
        return names
    }

    // MARK: - Private

    private func dictionary() -> [String: Any]? {
        (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }

    private var testPlan: [String: Any]? {
        dictionary()?["TestPlan"] as? [String: Any]
    }
}
