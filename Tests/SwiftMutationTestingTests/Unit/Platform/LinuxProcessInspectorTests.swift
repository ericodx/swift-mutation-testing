import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("LinuxProcessInspector")
struct LinuxProcessInspectorTests {

    @Test("Given a proc tree with a child and a grandchild, when snapshotted, then every numeric entry is read")
    func snapshotsEveryProcess() throws {
        let root = try makeProc([
            (10, "10 (sh) S 1 10 10 0 -1 4194304 1 0 0 0", "/bin/sh\u{0}-c\u{0}sleep 30\u{0}"),
            (11, "11 (sleep) S 10 10 10 0 -1 4194304 1 0 0 0", "sleep\u{0}30\u{0}"),
            (12, "12 (tail) S 11 12 10 0 -1 4194304 1 0 0 0", "tail\u{0}-f\u{0}"),
        ])
        defer { FileHelpers.cleanup(root) }
        let inspector = LinuxProcessInspector(root: root)

        #expect(Set(inspector.snapshot().map(\.pid)) == [10, 11, 12])
        #expect(Set(inspector.descendants(of: 10)) == [11, 12])
        #expect(inspector.detachedDescendants(of: 10) == [12])
        #expect(inspector.all().sorted() == [10, 11, 12])
    }

    @Test(
        "Given a command name with spaces and parentheses, when its stat line is read, then the fields after it are right"
    )
    func aCommandNameWithSpacesAndParenthesesIsSkipped() {
        let entry = LinuxProcessInspector.entry(of: 7, stat: "7 (my (odd) cmd) R 3 4 5 0 -1 4194560 2 0 0 0")

        #expect(entry == ProcessEntry(pid: 7, parentPID: 3, groupID: 4))
    }

    @Test("Given a stat line without the closing parenthesis or too few fields, when read, then there is no entry")
    func aMalformedStatLineYieldsNoEntry() {
        #expect(LinuxProcessInspector.entry(of: 7, stat: "7 (sh S 1 2 3") == nil)
        #expect(LinuxProcessInspector.entry(of: 7, stat: "7 (sh) S 1") == nil)
        #expect(LinuxProcessInspector.entry(of: 7, stat: "7 (sh) S one two three") == nil)
    }

    @Test("Given a cmdline file, when the arguments are read, then they are split at the NUL bytes")
    func readsTheArgumentsFromCmdline() throws {
        let root = try makeProc([
            (20, "20 (tool) S 1 20 20 0 -1 4194304 1 0 0 0", "/bin/tool\u{0}--flag\u{0}value\u{0}")
        ])
        defer { FileHelpers.cleanup(root) }

        #expect(LinuxProcessInspector(root: root).arguments(of: 20) == ["/bin/tool", "--flag", "value"])
    }

    @Test("Given no such process, when its arguments are read, then nothing is returned")
    func aMissingProcessHasNoArguments() throws {
        let root = try makeProc([])
        defer { FileHelpers.cleanup(root) }

        #expect(LinuxProcessInspector(root: root).arguments(of: 404) == nil)
        #expect(LinuxProcessInspector(root: root).snapshot().isEmpty)
    }

    @Test("Given entries that are not processes, when snapshotted, then they are ignored")
    func nonNumericEntriesAreIgnored() throws {
        let root = try makeProc([(30, "30 (init) S 0 30 30 0 -1 4194304 1 0 0 0", "init\u{0}")])
        defer { FileHelpers.cleanup(root) }
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("sys"), withIntermediateDirectories: true)
        try "x".write(to: root.appendingPathComponent("uptime"), atomically: true, encoding: .utf8)

        #expect(LinuxProcessInspector(root: root).snapshot() == [ProcessEntry(pid: 30, parentPID: 0, groupID: 30)])
    }

    @Test("Given a root that does not exist, when snapshotted, then there are no processes")
    func anUnreadableRootHasNoProcesses() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("no-proc-\(UUID().uuidString)")

        #expect(LinuxProcessInspector(root: root).snapshot().isEmpty)
    }

    @Test("Given no root, when an inspector is made, then it reads the system's proc file system")
    func theDefaultRootIsProc() {
        #expect(LinuxProcessInspector().root.path == "/proc")
    }

    @Test(
        "Given the real proc file system, when this process is inspected, then it and its arguments are found",
        .linuxOnly)
    func readsTheRealProcFileSystem() {
        let inspector = LinuxProcessInspector()

        #expect(inspector.all().contains(getpid()))
        #expect(inspector.arguments(of: getpid())?.isEmpty == false)
    }

    // MARK: - Private

    private func makeProc(_ processes: [(pid: Int32, stat: String, cmdline: String)]) throws -> URL {
        let root = try FileHelpers.makeTemporaryDirectory()
        for process in processes {
            let directory = root.appendingPathComponent("\(process.pid)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try process.stat.write(to: directory.appendingPathComponent("stat"), atomically: true, encoding: .utf8)
            try process.cmdline.write(
                to: directory.appendingPathComponent("cmdline"), atomically: true, encoding: .utf8)
        }
        return root
    }
}
