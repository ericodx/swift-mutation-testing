import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("XCTestRunPlist")
struct XCTestRunPlistTests {
    @Test("Given invalid data, when initialized, then returns nil")
    func initReturnsNilForInvalidPlist() {
        let plist = XCTestRunPlist(Data("not a plist".utf8))

        #expect(plist == nil)
    }

    @Test("Given valid plist data, when initialized, then returns non-nil instance")
    func initSucceedsForValidPlist() throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["__xctestrun_metadata__": ["FormatVersion": 1]],
            format: .xml,
            options: 0
        )

        let plist = XCTestRunPlist(data)

        #expect(plist != nil)
    }

    @Test("Given new-format plist, when activating mutant, then env var is injected into TestTargets")
    func activatingInjectsEnvVarInNewFormat() throws {
        let plistDict: [String: Any] = [
            "TestConfigurations": [
                [
                    "Name": "Config",
                    "TestTargets": [
                        ["BlueprintName": "AppTests", "EnvironmentVariables": [:] as [String: String]]
                    ],
                ] as [String: Any]
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
        let plist = try #require(XCTestRunPlist(data))

        let result = plist.activating("id_0")
        let resultDict = try #require(
            PropertyListSerialization.propertyList(from: result, options: [], format: nil) as? [String: Any]
        )
        let configs = try #require(resultDict["TestConfigurations"] as? [[String: Any]])
        let targets = try #require(configs[0]["TestTargets"] as? [[String: Any]])
        let envVars = try #require(targets[0]["EnvironmentVariables"] as? [String: String])

        #expect(envVars["__SWIFT_MUTATION_TESTING_ACTIVE"] == "id_0")
    }

    @Test(
        "Given an activation file, when activating a mutant, then every target is told where to write it",
        arguments: [true, false]
    )
    func activatingInjectsTheActivationFile(newFormat: Bool) throws {
        let plistDict: [String: Any] =
            newFormat
            ? ["TestConfigurations": [["TestTargets": [["BlueprintName": "AppTests"]]] as [String: Any]]]
            : ["__xctestrun_metadata__": ["FormatVersion": 1], "AppTests": ["BlueprintName": "AppTests"]]
        let data = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
        let plist = try #require(XCTestRunPlist(data))

        let result = plist.activating("id_2", activationFile: "/sandbox/.xmr-activation/id_2-1")
        let resultDict = try #require(
            PropertyListSerialization.propertyList(from: result, options: [], format: nil) as? [String: Any]
        )
        let target: [String: Any]
        if newFormat {
            let configs = try #require(resultDict["TestConfigurations"] as? [[String: Any]])
            target = try #require((configs[0]["TestTargets"] as? [[String: Any]])?[0])
        } else {
            target = try #require(resultDict["AppTests"] as? [String: Any])
        }
        let envVars = try #require(target["EnvironmentVariables"] as? [String: String])

        #expect(envVars["__SWIFT_MUTATION_TESTING_ACTIVE"] == "id_2")
        #expect(envVars[ActivationMarker.environmentVariable] == "/sandbox/.xmr-activation/id_2-1")
    }

    @Test("Given legacy-format plist, when activating mutant, then env var is injected into target dict")
    func activatingInjectsEnvVarInLegacyFormat() throws {
        let plistDict: [String: Any] = [
            "__xctestrun_metadata__": ["FormatVersion": 1],
            "AppTests": ["EnvironmentVariables": [:] as [String: String]],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
        let plist = try #require(XCTestRunPlist(data))

        let result = plist.activating("id_1")
        let resultDict = try #require(
            PropertyListSerialization.propertyList(from: result, options: [], format: nil) as? [String: Any]
        )
        let targetDict = try #require(resultDict["AppTests"] as? [String: Any])
        let envVars = try #require(targetDict["EnvironmentVariables"] as? [String: String])

        #expect(envVars["__SWIFT_MUTATION_TESTING_ACTIVE"] == "id_1")
    }

    @Test("Given legacy-format plist with non-dict value key, when activating mutant, then non-dict key is skipped")
    func activatingSkipsNonDictValueKeyInLegacyFormat() throws {
        let plistDict: [String: Any] = [
            "__xctestrun_metadata__": ["FormatVersion": 1],
            "AppTests": ["EnvironmentVariables": [:] as [String: String]],
            "versionString": "1.0",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
        let plist = try #require(XCTestRunPlist(data))

        let result = plist.activating("id_x")
        let resultDict = try #require(
            PropertyListSerialization.propertyList(from: result, options: [], format: nil) as? [String: Any]
        )

        #expect(resultDict["versionString"] as? String == "1.0")
        let appTests = try #require(resultDict["AppTests"] as? [String: Any])
        let envVars = try #require(appTests["EnvironmentVariables"] as? [String: String])
        #expect(envVars["__SWIFT_MUTATION_TESTING_ACTIVE"] == "id_x")
    }

    @Test("Given new-format plist without EnvironmentVariables, when activating, then env var is created")
    func activatingCreatesEnvVarsInNewFormatWhenMissing() throws {
        let plistDict: [String: Any] = [
            "TestConfigurations": [
                [
                    "Name": "Config",
                    "TestTargets": [
                        ["BlueprintName": "AppTests"] as [String: Any]
                    ],
                ] as [String: Any]
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
        let plist = try #require(XCTestRunPlist(data))

        let result = plist.activating("id_new")
        let resultDict = try #require(
            PropertyListSerialization.propertyList(from: result, options: [], format: nil) as? [String: Any]
        )
        let configs = try #require(resultDict["TestConfigurations"] as? [[String: Any]])
        let targets = try #require(configs[0]["TestTargets"] as? [[String: Any]])
        let envVars = try #require(targets[0]["EnvironmentVariables"] as? [String: String])

        #expect(envVars["__SWIFT_MUTATION_TESTING_ACTIVE"] == "id_new")
    }

    @Test("Given legacy-format plist without EnvironmentVariables, when activating, then env var is created")
    func activatingCreatesEnvVarsInLegacyFormatWhenMissing() throws {
        let plistDict: [String: Any] = [
            "__xctestrun_metadata__": ["FormatVersion": 1],
            "AppTests": ["BlueprintName": "AppTests"] as [String: Any],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
        let plist = try #require(XCTestRunPlist(data))

        let result = plist.activating("id_leg")
        let resultDict = try #require(
            PropertyListSerialization.propertyList(from: result, options: [], format: nil) as? [String: Any]
        )
        let targetDict = try #require(resultDict["AppTests"] as? [String: Any])
        let envVars = try #require(targetDict["EnvironmentVariables"] as? [String: String])

        #expect(envVars["__SWIFT_MUTATION_TESTING_ACTIVE"] == "id_leg")
    }

    @Test("Given legacy-format plist, when activating mutant, then metadata key is not modified")
    func activatingDoesNotModifyMetadataKey() throws {
        let plistDict: [String: Any] = [
            "__xctestrun_metadata__": ["FormatVersion": 1],
            "AppTests": ["EnvironmentVariables": [:] as [String: String]],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
        let plist = try #require(XCTestRunPlist(data))

        let result = plist.activating("id_2")
        let resultDict = try #require(
            PropertyListSerialization.propertyList(from: result, options: [], format: nil) as? [String: Any]
        )
        let metadata = try #require(resultDict["__xctestrun_metadata__"] as? [String: Any])

        #expect(metadata["EnvironmentVariables"] == nil)
    }

    @Test("Given the plist cannot be written back, when activating, then the original bytes are returned")
    func aPlistThatCannotBeSerialisedIsReturnedAsIs() throws {
        struct Unserialisable: Error {}

        let data = try PropertyListSerialization.data(
            fromPropertyList: ["TestConfigurations": [["TestTargets": [["EnvironmentVariables": [:]]]]]],
            format: .xml, options: 0
        )
        let plist = try #require(XCTestRunPlist(data))

        let result = plist.activating("m1", serialize: { _ in throw Unserialisable() })

        #expect(result == data)
    }

    @Test(
        "Given several TestConfigurations, when activating, then every target of every configuration carries the id"
    )
    func activatingReachesEveryConfiguration() throws {
        let plistDict: [String: Any] = [
            "TestConfigurations": [
                ["Name": "Default", "TestTargets": [["BlueprintName": "AppTests"], ["BlueprintName": "UITests"]]],
                ["Name": "French", "TestTargets": [["BlueprintName": "AppTests", "TestLanguage": "fr"]]],
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
        let plist = try #require(XCTestRunPlist(data))

        let result = plist.activating("id_7")
        let resultDict = try #require(
            PropertyListSerialization.propertyList(from: result, options: [], format: nil) as? [String: Any]
        )
        let configs = try #require(resultDict["TestConfigurations"] as? [[String: Any]])
        let targets = configs.flatMap { $0["TestTargets"] as? [[String: Any]] ?? [] }
        let ids = targets.map { target in
            (target["EnvironmentVariables"] as? [String: String])?["__SWIFT_MUTATION_TESTING_ACTIVE"]
        }

        #expect(configs.count == 2)
        #expect(ids == ["id_7", "id_7", "id_7"])
    }

    @Test("Given a plist with a TestPlan block, when read, then its name and default flag are exposed")
    func readsTheTestPlan() throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["TestPlan": ["Name": "Smoke", "IsDefault": true], "TestConfigurations": []],
            format: .xml, options: 0
        )
        let plist = try #require(XCTestRunPlist(data))

        #expect(plist.testPlanName == "Smoke")
        #expect(plist.isDefaultTestPlan)
    }

    @Test("Given a legacy plist without a TestPlan block, when read, then there is no plan name and no default")
    func aLegacyPlistHasNoTestPlan() throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["__xctestrun_metadata__": ["FormatVersion": 1], "AppTests": [:] as [String: Any]],
            format: .xml, options: 0
        )
        let plist = try #require(XCTestRunPlist(data))

        #expect(plist.testPlanName == nil)
        #expect(!plist.isDefaultTestPlan)
    }
}
