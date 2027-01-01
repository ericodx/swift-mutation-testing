import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("WarmSandboxes")
struct WarmSandboxesTests {

    @Test("Given a project, when a slot is claimed twice without a release, then the second claim takes the next slot")
    func claimsTheNextFreeSlot() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let project = try makeProject(in: dir)
        let warm = WarmSandboxes(directory: dir.appendingPathComponent("sandboxes"))

        let (first, firstSlot) = try warm.claim(projectPath: project.path)
        let (second, secondSlot) = try warm.claim(projectPath: project.path)
        defer {
            firstSlot.unlock()
            secondSlot.unlock()
        }

        #expect(firstSlot.index == 0)
        #expect(secondSlot.index == 1)
        #expect(first.lastPathComponent == WarmSandboxes.name(for: project.path, slot: 0))
        #expect(second.lastPathComponent == WarmSandboxes.name(for: project.path, slot: 1))
        #expect(first.lastPathComponent.hasPrefix(WarmSandboxes.prefix))
        #expect(
            try String(contentsOf: first.appendingPathComponent(WarmSandboxes.lockName), encoding: .utf8)
                == "\(getpid())\n"
        )
        #expect(
            try String(contentsOf: first.appendingPathComponent(WarmSandboxes.projectName), encoding: .utf8)
                == project.resolvingSymlinksInPath().path
        )
    }

    @Test("Given a slot whose lock cannot be created, when claimed, then the error names the lock's path")
    func aLockThatCannotBeCreatedFailsTheClaim() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let project = try makeProject(in: dir)
        let warm = WarmSandboxes(directory: dir.appendingPathComponent("sandboxes"))
        let lock = warm.directory
            .appendingPathComponent(WarmSandboxes.name(for: project.path, slot: 0))
            .appendingPathComponent(WarmSandboxes.lockName)
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: true)

        #expect(throws: WarmSandboxes.LockError.self) { try warm.claim(projectPath: project.path) }
        #expect(
            WarmSandboxes.LockError(path: lock.path).errorDescription
                == "The warm sandbox lock at \(lock.path) could not be created."
        )
    }

    @Test("Given a released slot, when claimed again, then the same slot is taken")
    func aReleasedSlotIsClaimedAgain() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let project = try makeProject(in: dir)
        let warm = WarmSandboxes(directory: dir.appendingPathComponent("sandboxes"))

        let (first, firstSlot) = try warm.claim(projectPath: project.path)
        firstSlot.unlock()
        let (again, againSlot) = try warm.claim(projectPath: project.path)
        defer { againSlot.unlock() }

        #expect(againSlot.index == 0)
        #expect(again.path == first.path)
    }

    @Test("Given a slot held by another process, when claimed, then the next slot is taken")
    func aSlotHeldByAnotherProcessIsSkipped() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let project = try makeProject(in: dir)
        let warm = WarmSandboxes(directory: dir.appendingPathComponent("sandboxes"))
        let (first, firstSlot) = try warm.claim(projectPath: project.path)
        firstSlot.unlock()

        let holder = try Self.holdLock(at: first.appendingPathComponent(WarmSandboxes.lockName))
        defer { holder.terminate() }

        let (second, secondSlot) = try warm.claim(projectPath: project.path)
        defer { secondSlot.unlock() }

        #expect(secondSlot.index == 1)
        #expect(second != first)
    }

    @Test("Given two projects, when named, then their slots differ, and a symlink to a project names the same slot")
    func theNameFollowsTheResolvedProject() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let project = try makeProject(in: dir)
        let other = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(other) }
        let link = dir.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: project)

        #expect(WarmSandboxes.key(for: project.path) == WarmSandboxes.key(for: link.path))
        #expect(WarmSandboxes.key(for: project.path) != WarmSandboxes.key(for: other.path))
        #expect(WarmSandboxes.key(for: project.path).count == 16)
    }

    @Test("Given free and held slots of a project, when removeAll called, then the free ones go and the held one stays")
    func removeAllLeavesAHeldSlot() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let project = try makeProject(in: dir)
        let other = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(other) }
        let warm = WarmSandboxes(directory: dir.appendingPathComponent("sandboxes"))

        let (held, heldSlot) = try warm.claim(projectPath: project.path)
        defer { heldSlot.unlock() }
        let (free, freeSlot) = try warm.claim(projectPath: project.path)
        freeSlot.unlock()
        let (foreign, foreignSlot) = try warm.claim(projectPath: other.path)
        foreignSlot.unlock()

        warm.removeAll(projectPath: project.path)

        #expect(FileManager.default.fileExists(atPath: held.path))
        #expect(!FileManager.default.fileExists(atPath: free.path))
        #expect(FileManager.default.fileExists(atPath: foreign.path))
        #expect(warm.slots(of: project.path).map(\.lastPathComponent) == [held.lastPathComponent])
    }

    @Test("Given slots whose recorded project is gone or kept, when abandoned ones removed, then only the gone go")
    func removeAbandonedFollowsTheRecordedProject() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let project = try makeProject(in: dir)
        let gone = try makeProject(in: dir, named: "gone")
        let held = try makeProject(in: dir, named: "held")
        let warm = WarmSandboxes(directory: dir.appendingPathComponent("sandboxes"))
        let (alive, aliveSlot) = try warm.claim(projectPath: project.path)
        aliveSlot.unlock()
        let (abandoned, abandonedSlot) = try warm.claim(projectPath: gone.path)
        abandonedSlot.unlock()
        let (locked, lockedSlot) = try warm.claim(projectPath: held.path)
        defer { lockedSlot.unlock() }
        let other = warm.directory.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try FileManager.default.removeItem(at: gone)
        try FileManager.default.removeItem(at: held)

        warm.removeAbandoned()

        #expect(FileManager.default.fileExists(atPath: alive.path))
        #expect(!FileManager.default.fileExists(atPath: abandoned.path))
        #expect(FileManager.default.fileExists(atPath: locked.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    @Test("Given slots without a project file, when abandoned ones removed, then those with no live link go")
    func removeAbandonedFollowsTheLinksOfASlotWithoutAProjectFile() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let project = try makeProject(in: dir)
        let warm = WarmSandboxes(directory: dir.appendingPathComponent("sandboxes"))
        let linked = try makeLegacySlot(in: warm.directory, named: "warm-linked-0")
        try FileManager.default.createDirectory(
            at: linked.appendingPathComponent("Sources/App"), withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            at: linked.appendingPathComponent("Sources/App/A.swift"),
            withDestinationURL: project.appendingPathComponent("A.swift")
        )
        let dangling = try makeLegacySlot(in: warm.directory, named: "warm-dangling-0")
        try FileManager.default.createSymbolicLink(
            at: dangling.appendingPathComponent("B.swift"),
            withDestinationURL: dir.appendingPathComponent("missing/B.swift")
        )
        let bare = try makeLegacySlot(in: warm.directory, named: "warm-bare-0")
        try FileHelpers.write("built", named: "App.o", in: bare.appendingPathComponent(".build"))
        let unlockable = warm.directory.appendingPathComponent("warm-file-0")
        try "not a directory".write(to: unlockable, atomically: true, encoding: .utf8)

        warm.removeAbandoned()

        #expect(FileManager.default.fileExists(atPath: linked.path))
        #expect(!FileManager.default.fileExists(atPath: dangling.path))
        #expect(!FileManager.default.fileExists(atPath: bare.path))
        #expect(FileManager.default.fileExists(atPath: unlockable.path))
    }

    @Test(
        "Given a sandbox from an earlier run, when pruned, then the build directories, the lock and the kept files stay"
    )
    func pruneKeepsTheBuildAndTheKeptFiles() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let sandbox = dir.appendingPathComponent("sandbox")
        for path in [
            ".build/debug/App.o", ".xmr-derived-data/Build/x", "lock", "project", "Sources/App/Kept.swift",
            "Sources/App/Stale.swift", "Sources/Other/Old.swift", "Package.swift",
        ] {
            let url = sandbox.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try path.write(to: url, atomically: true, encoding: .utf8)
        }

        try WarmSandboxes(directory: dir).prune(sandbox, keeping: ["Sources/App/Kept.swift"])

        let remaining = try FileManager.default.subpathsOfDirectory(atPath: sandbox.path).sorted()
        #expect(
            remaining == [
                ".build", ".build/debug", ".build/debug/App.o", ".xmr-derived-data", ".xmr-derived-data/Build",
                ".xmr-derived-data/Build/x", "Sources", "Sources/App", "Sources/App/Kept.swift", "lock", "project",
            ]
        )
    }

    // MARK: - Private

    private func makeProject(in dir: URL, named name: String = "project") throws -> URL {
        let project = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try FileHelpers.write("let a = 1", named: "A.swift", in: project)
        return project
    }

    private func makeLegacySlot(in directory: URL, named name: String) throws -> URL {
        let slot = directory.appendingPathComponent(name)
        try FileManager.default.createDirectory(
            at: slot.appendingPathComponent(".build"), withIntermediateDirectories: true
        )
        try FileHelpers.write("0\n", named: WarmSandboxes.lockName, in: slot)
        return slot
    }

    private static func holdLock(at url: URL) throws -> Process {
        let process = Process()
        #if os(Linux)
            process.executableURL = URL(fileURLWithPath: "/usr/bin/flock")
            process.arguments = [url.path, "-c", "echo locked; sleep 60"]
        #else
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = [
                "-c",
                "import fcntl, sys, time; f = open(sys.argv[1], 'w'); fcntl.flock(f, fcntl.LOCK_EX); "
                    + "print('locked', flush=True); time.sleep(60)",
                url.path,
            ]
        #endif
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        _ = pipe.fileHandleForReading.readData(ofLength: 7)
        return process
    }
}
