import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("TestCoverage — Linux XCTest output")
struct TestCoverageLinuxTests {
    private let record = SupportDeclarations.reachedMarker + " abcd1234:9"
    private let started = "Test Case 'AddTests.testAdd' started at 2027-01-01 14:57:04.720"
    private let passed = "Test Case 'AddTests.testAdd' passed (0.125 seconds)"
    private let listing = ["Pkg.AddTests/testAdd", "Pkg.AddTests/testMore"]

    @Test("Given Linux XCTest lines and a listing, when parsed, then the site belongs to the qualified test")
    func linuxLinesAreQualifiedThroughTheListing() {
        let output = [started, "", record, passed, "Test Suite 'AddTests' passed at 2027-01-01 14:57:04.721"]
            .joined(separator: "\n")

        let coverage = CoverageOutputParser(xctestListing: listing).parse(output)

        #expect(coverage.sites == ["abcd1234:9": [TestReference(library: .xctest, id: "Pkg.AddTests/testAdd")]])
        #expect(coverage.outside.isEmpty)
    }

    @Test("Given Linux XCTest lines and no listing, when parsed, then the test keeps the unqualified id")
    func linuxLinesWithoutAListingStayUnqualified() {
        let coverage = CoverageOutputParser().parse([started, record, passed].joined(separator: "\n"))

        #expect(coverage.sites == ["abcd1234:9": [TestReference(library: .xctest, id: "AddTests/testAdd")]])
    }

    @Test("Given a type name two modules share, when parsed, then the site belongs to both qualified tests")
    func anAmbiguousTypeReachesEveryCandidate() {
        let listing = ["A.AddTests/testAdd", "B.AddTests/testAdd"]

        let parsed = CoverageOutputParser(xctestListing: listing)
            .parse([started, record, record, passed].joined(separator: "\n"), measuring: .xctest)

        #expect(parsed.coverage.sites["abcd1234:9"]?.map(\.id) == ["A.AddTests/testAdd", "B.AddTests/testAdd"])
        #expect(parsed.durations.values.allSatisfy { $0 == 0.125 })
        #expect(parsed.durations.count == 2)
    }

    @Test(
        "Given Linux durations, when measured, then a rounded-down zero counts as a millisecond and a bare zero is dropped"
    )
    func linuxDurations() {
        for (end, expected) in [("passed (0.125 seconds)", 0.125), ("passed (0.0 seconds)", 0.001)] {
            let parsed = CoverageOutputParser(xctestListing: listing)
                .parse(
                    [started, record, "Test Case 'AddTests.testAdd' \(end)"].joined(separator: "\n"), measuring: .xctest
                )
            #expect(parsed.durations == [TestReference(library: .xctest, id: "Pkg.AddTests/testAdd"): expected])
        }
        for end in ["passed (0 seconds)", "failed (0.1 seconds)", "skipped (0.1 seconds)"] {
            let parsed = CoverageOutputParser(xctestListing: listing)
                .parse(
                    [started, record, "Test Case 'AddTests.testAdd' \(end)"].joined(separator: "\n"), measuring: .xctest
                )
            #expect(parsed.durations.isEmpty)
            #expect(parsed.coverage.sites["abcd1234:9"]?.count == 1)
        }
    }

    @Test("Given a failed Linux case, when parsed, then the window closes and later records are outside")
    func aFailedCaseClosesTheWindow() {
        let output = [started, record, "Test Case 'AddTests.testAdd' failed (0.001 seconds)", record]
            .joined(separator: "\n")

        let coverage = CoverageOutputParser(xctestListing: listing).parse(output)

        #expect(coverage.sites["abcd1234:9"]?.count == 1)
        #expect(coverage.outside == ["abcd1234:9"])
    }

    @Test(
        "Given lines that look like a case but are not one, when parsed, then no window opens",
        arguments: [
            "Test Case 'testAdd' started at 2027-01-01", "Test Case 'Add Tests.testAdd' started at 2027-01-01",
            "Test Case 'AddTests.' started at 2027-01-01", "Test Case '.testAdd' started at 2027-01-01",
            "Test Case 'AddTests.testAdd started at 2027-01-01", "Test Case 'AddTests.test Add' started at 2027",
        ]
    )
    func malformedCaseLinesOpenNoWindow(line: String) {
        let coverage = CoverageOutputParser(xctestListing: listing).parse([line, record].joined(separator: "\n"))

        #expect(coverage.outside == ["abcd1234:9"])
        #expect(coverage.sites["abcd1234:9"] == [])
    }

    @Test(
        "Given the XCTest output captured on Linux, when parsed with its listing, then each site has its test and time")
    func capturedLinuxXCTestOutput() throws {
        let output = try loadTestFixture("coverage_linux_xctest")
        let listing = ["testAdd", "testIsInRange", "testIsPositive", "testSubtract"].map {
            "CalcLibraryTests.CalcLibraryTests/\($0)"
        }

        let parsed = CoverageOutputParser(xctestListing: listing).parse(output, measuring: .xctest)

        let sites = parsed.coverage.sites.mapValues { $0.map(\.id) }
        #expect(
            sites == [
                "f71ade08:60": ["CalcLibraryTests.CalcLibraryTests/testAdd"],
                "304dfe72:60": ["CalcLibraryTests.CalcLibraryTests/testIsInRange"],
                "f71ade08:163": ["CalcLibraryTests.CalcLibraryTests/testIsPositive"],
                "f71ade08:115": ["CalcLibraryTests.CalcLibraryTests/testSubtract"],
            ])
        #expect(parsed.coverage.outside.isEmpty)
        #expect(
            parsed.durations[TestReference(library: .xctest, id: "CalcLibraryTests.CalcLibraryTests/testAdd")] == 0.001)
        #expect(parsed.durations.count == 4)
    }

    @Test("Given the Swift Testing stream captured on Linux, when parsed, then the events place every site and time")
    func capturedLinuxSwiftTestingStream() throws {
        let output = try loadTestFixture("coverage_linux_swift_testing")

        let parsed = CoverageOutputParser().parse(output, measuring: .swiftTesting)

        let sites = parsed.coverage.sites.mapValues { $0.map(\.id) }
        #expect(
            sites == [
                "921d8b91:90": ["CoreATests.AdderTests/adds()"],
                "921d8b91:145": ["CoreATests.AdderTests/positive()"],
                "77e98d52:100": ["CoreBTests.MultiplierTests/multiplies()"],
                "77e98d52:151": ["CoreBTests.MultiplierTests/even()"],
            ])
        #expect(parsed.coverage.outside.isEmpty)
        #expect(parsed.durations.count == 4)
        #expect(parsed.durations.values.allSatisfy { $0 > 0 && $0 < 0.01 })
    }
}
