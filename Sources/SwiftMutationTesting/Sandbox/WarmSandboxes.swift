import Foundation

struct WarmSandboxes: Sendable {
    static let prefix = "warm-"
    static let lockName = "lock"
    static let projectName = "project"
    static let keptDirectories: Set<String> = [".build", ".xmr-derived-data"]
    static let keptFiles: Set<String> = [lockName, projectName]

    var directory: URL = SandboxName.directory

    struct Slot: Sendable {
        let index: Int
        let lockDescriptor: Int32

        func unlock() {
            close(lockDescriptor)
        }
    }

    struct LockError: Error, LocalizedError {
        let path: String

        var errorDescription: String? {
            "The warm sandbox lock at \(path) could not be created."
        }
    }

    static func key(for projectPath: String) -> String {
        SHA256.hash(data: Data(canonicalPath(of: projectPath).utf8)).prefix(8).map { String(format: "%02x", $0) }
            .joined()
    }

    static func canonicalPath(of projectPath: String) -> String {
        URL(fileURLWithPath: projectPath).resolvingSymlinksInPath().path
    }

    static func name(for projectPath: String, slot: Int) -> String {
        "\(prefix)\(key(for: projectPath))-\(slot)"
    }

    func claim(projectPath: String, from index: Int = 0) throws -> (URL, Slot) {
        let url = directory.appendingPathComponent(Self.name(for: projectPath, slot: index))
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        guard let descriptor = try Self.lock(url.appendingPathComponent(Self.lockName)) else {
            return try claim(projectPath: projectPath, from: index + 1)
        }
        _ = FileManager.default.createFile(
            atPath: url.appendingPathComponent(Self.projectName).path,
            contents: Data(Self.canonicalPath(of: projectPath).utf8)
        )
        return (url, Slot(index: index, lockDescriptor: descriptor))
    }

    func slots(of projectPath: String) -> [URL] {
        let prefix = "\(Self.prefix)\(Self.key(for: projectPath))-"
        let contents =
            (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return contents.filter { $0.lastPathComponent.hasPrefix(prefix) }.sorted { $0.path < $1.path }
    }

    func removeAll(projectPath: String) {
        for url in slots(of: projectPath) {
            guard let descriptor = try? Self.lock(url.appendingPathComponent(Self.lockName)) else { continue }
            try? FileManager.default.removeItem(at: url)
            close(descriptor)
        }
    }

    func removeAbandoned() {
        let contents =
            (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in contents where url.lastPathComponent.hasPrefix(Self.prefix) {
            guard let descriptor = try? Self.lock(url.appendingPathComponent(Self.lockName)) else { continue }
            if Self.isAbandoned(url) { try? FileManager.default.removeItem(at: url) }
            close(descriptor)
        }
    }

    func prune(_ sandboxURL: URL, keeping kept: Set<String>) throws {
        try prune(sandboxURL, relativePath: "", keeping: kept)
    }

    // MARK: - Private

    private static func isAbandoned(_ slot: URL) -> Bool {
        if let recorded = try? String(contentsOf: slot.appendingPathComponent(projectName), encoding: .utf8) {
            return !FileManager.default.fileExists(atPath: recorded)
        }
        return !holdsAResolvingLink(slot, atTopLevel: true)
    }

    private static func holdsAResolvingLink(_ directory: URL, atTopLevel: Bool) -> Bool {
        let items =
            (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]
            )) ?? []
        return items.contains { item in
            if atTopLevel, keptDirectories.contains(item.lastPathComponent) { return false }
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true { return FileManager.default.fileExists(atPath: item.path) }
            return values?.isDirectory == true && holdsAResolvingLink(item, atTopLevel: false)
        }
    }

    private static func lock(_ url: URL) throws -> Int32? {
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw LockError(path: url.path) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            return nil
        }
        _ = ftruncate(descriptor, 0)
        let owner = "\(getpid())\n"
        owner.withCString { _ = write(descriptor, $0, strlen($0)) }
        return descriptor
    }

    private func prune(_ directory: URL, relativePath: String, keeping kept: Set<String>) throws {
        let items = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        )

        for item in items {
            let name = item.lastPathComponent
            let itemRelativePath = relativePath.isEmpty ? name : relativePath + "/" + name

            if relativePath.isEmpty, Self.keptDirectories.contains(name) || Self.keptFiles.contains(name) { continue }
            if kept.contains(itemRelativePath) { continue }

            let values = try item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let holdsKeptFiles = kept.contains { $0.hasPrefix(itemRelativePath + "/") }

            if holdsKeptFiles, values.isDirectory == true, values.isSymbolicLink != true {
                try prune(item, relativePath: itemRelativePath, keeping: kept)
            } else {
                try FileManager.default.removeItem(at: item)
            }
        }
    }
}
