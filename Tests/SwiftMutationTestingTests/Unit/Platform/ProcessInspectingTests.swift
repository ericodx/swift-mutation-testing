import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("ProcessInspecting")
struct ProcessInspectingTests {

    private struct TableInspector: ProcessInspecting {
        let entries: [ProcessEntry]

        func snapshot() -> [ProcessEntry] { entries }
        func arguments(of _: pid_t) -> [String]? { nil }
    }

    private let table = TableInspector(entries: [
        ProcessEntry(pid: 1, parentPID: 0, groupID: 1),
        ProcessEntry(pid: 2, parentPID: 1, groupID: 2),
        ProcessEntry(pid: 10, parentPID: 2, groupID: 2),
        ProcessEntry(pid: 11, parentPID: 2, groupID: 11),
        ProcessEntry(pid: 12, parentPID: 11, groupID: 11),
        ProcessEntry(pid: 20, parentPID: 1, groupID: 20),
    ])

    @Test("Given a table, when descendants are asked for, then children at every depth are found and strangers are not")
    func descendantsAreWalkedAtEveryDepth() {
        #expect(Set(table.descendants(of: 2)) == [10, 11, 12])
        #expect(table.descendants(of: 20).isEmpty)
    }

    @Test(
        "Given descendants in and out of the process group, when detached ones are asked for, then only those outside")
    func detachedDescendantsAreOutsideTheGroup() {
        #expect(Set(table.detachedDescendants(of: 2)) == [11, 12])
    }

    @Test("Given pid 1 or below, when descendants are asked for, then nothing is returned")
    func refusesToWalkFromInit() {
        #expect(table.descendants(of: 1).isEmpty)
        #expect(table.descendants(of: 0).isEmpty)
        #expect(table.descendants(of: -1).isEmpty)
    }

    @Test("Given a table, when every process is listed, then pid 1 is left out")
    func allLeavesOutInit() {
        #expect(table.all().sorted() == [2, 10, 11, 12, 20])
    }

    @Test("Given a table whose parent links form a cycle, when descendants are asked for, then each pid is listed once")
    func aCycleIsWalkedOnce() {
        let cyclic = TableInspector(entries: [
            ProcessEntry(pid: 2, parentPID: 12, groupID: 2),
            ProcessEntry(pid: 11, parentPID: 2, groupID: 2),
            ProcessEntry(pid: 12, parentPID: 11, groupID: 2),
        ])

        #expect(Set(cyclic.descendants(of: 2)) == [11, 12])
        #expect(cyclic.descendants(of: 2).count == 2)
    }
}
