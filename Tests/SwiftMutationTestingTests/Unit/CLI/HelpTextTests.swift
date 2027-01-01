import Testing

@testable import SwiftMutationTesting

@Suite("HelpText")
struct HelpTextTests {
    @Test("Given the help, when the Sonar option is described, then it names the format the reporter writes")
    func sonarOutputIsAGenericIssueImport() throws {
        let line = try #require(HelpText.usage.split(separator: "\n").first { $0.contains("--sonar-output") })

        #expect(line.contains("generic issue import"))
        #expect(!line.lowercased().contains("coverage"))
    }

    @Test("Given the help, when the xcodebuild argument option is described, then it says it repeats for Xcode only")
    func xcodebuildArgumentIsDescribed() throws {
        let line = try #require(HelpText.usage.split(separator: "\n").first { $0.contains("--xcodebuild-arg <arg>") })

        #expect(line.contains("repeatable"))
        #expect(line.contains("Xcode only"))
    }

    @Test("Given the help, when the test launcher option is described, then it says it applies to SwiftPM only")
    func testLauncherIsDescribed() throws {
        let line = try #require(HelpText.usage.split(separator: "\n").first { $0.contains("--test-launcher <path>") })

        #expect(line.contains("SwiftPM only"))
    }

    @Test("Given the help, when the commands are listed, then operators is among them, with a usage line")
    func operatorsIsACommand() throws {
        let lines = HelpText.usage.split(separator: "\n")

        #expect(lines.contains { $0.hasPrefix("  operators ") && $0.contains("tier") })
        #expect(lines.contains { $0.contains("--operator-tier <tier>") && $0.hasSuffix("or experimental") })
        #expect(!HelpText.usage.contains("conservative"))
        #expect(lines.contains { $0.contains("swift-mutation-testing operators [<identifier>]") })
    }

    @Test("Given the help, when the diagnostics option is described, then it names the xcode style")
    func diagnosticsIsDescribed() throws {
        let lines = HelpText.usage.split(separator: "\n")
        let line = try #require(lines.first { $0.contains("--diagnostics <style>") })

        #expect(line.contains("undetected mutant"))
        #expect(HelpText.usage.contains("style an editor reads as an issue: xcode"))
    }

    @Test("Given the help, when the timing option is described, then it says the time is split by phase")
    func timingIsDescribed() throws {
        let line = try #require(HelpText.usage.split(separator: "\n").first { $0.contains("--timing") })

        #expect(line.contains("phases"))
    }
}

extension HelpTextTests {
    @Test("Given the help, when reading the timeout factor, then the default and disable switch are visible")
    func deadlineHelp() throws {
        let line = try #require(HelpText.usage.split(separator: "\n").first { $0.contains("--timeout-factor <number>") })
        #expect(line.contains("4") && line.contains("0") && line.contains("disable"))
    }
}
