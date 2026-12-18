import Foundation

actor CacheStore {

    init(
        storePath: String,
        noCache: Bool = false,
        planJournal: PlanJournal? = nil,
        fileSystem: FileSystem = FileSystem(),
        journalWarning: OnceWarning = OnceWarning()
    ) {
        self.storePath = storePath
        self.noCache = noCache
        self.planJournal = planJournal
        self.fileSystem = fileSystem
        self.journalWarning = journalWarning
        self.entries = [:]
        self.killerTestFiles = [:]
        self.activations = [:]
        self.durations = [:]
    }

    static let directoryName = ".swift-mutation-testing-cache"
    static let formatVersion = 6
    static let journalName = "journal.jsonl"

    private let storePath: String
    private let noCache: Bool
    private let planJournal: PlanJournal?
    private let fileSystem: FileSystem
    private let journalWarning: OnceWarning
    private var entries: [MutantCacheKey: ExecutionStatus]
    private var killerTestFiles: [MutantCacheKey: String]
    private var activations: [MutantCacheKey: Bool]
    private var durations: [MutantCacheKey: Double]

    private var metadataPath: String {
        let url = URL(fileURLWithPath: storePath)
        return url.deletingLastPathComponent().appendingPathComponent("metadata.json").path
    }

    private var journalPath: String {
        let url = URL(fileURLWithPath: storePath)
        return url.deletingLastPathComponent().appendingPathComponent(Self.journalName).path
    }

    private struct CacheEntry: Codable {
        let key: MutantCacheKey
        let status: ExecutionStatus?
        let killerTestFile: String?
        let activated: Bool?
        let duration: Double?
    }

    struct CacheMetadata: Codable, Sendable {

        init(
            testFileHashes: [String: String],
            testSelection: CacheTestSelection? = nil,
            sourceHashes: [String: String]? = nil,
            coverage: TestCoverage? = nil,
            formatVersion: Int = CacheStore.formatVersion
        ) {
            self.formatVersion = formatVersion
            self.testFileHashes = testFileHashes
            self.testSelection = testSelection
            self.sourceHashes = sourceHashes
            self.coverage = coverage
        }

        let formatVersion: Int
        let testFileHashes: [String: String]
        let testSelection: CacheTestSelection?
        let sourceHashes: [String: String]?
        var coverage: TestCoverage?
    }

    private(set) var coverage: TestCoverage?

    func adoptCoverage(
        unless diff: TestFileDiff, sourceHashes: [String: String], selection: CacheTestSelection?
    ) throws {
        guard
            !diff.hasChanges, let stored = try loadMetadata(), stored.sourceHashes == sourceHashes,
            stored.testSelection == selection, let coverage = stored.coverage
        else { return }
        self.coverage = coverage
    }

    func storeCoverage(_ coverage: TestCoverage) {
        guard !noCache else { return }
        self.coverage = self.coverage?.updated(with: coverage) ?? coverage
    }

    func result(for key: MutantCacheKey) -> ExecutionStatus? {
        noCache ? nil : entries[key]
    }

    func killerTestFile(for key: MutantCacheKey) -> String? {
        noCache ? nil : killerTestFiles[key]
    }

    func activated(for key: MutantCacheKey) -> Bool? {
        noCache ? nil : activations[key]
    }

    func durations(for mutants: [MutantDescriptor]) -> [Double?] {
        mutants.map { noCache ? nil : durations[MutantCacheKey.make(for: $0)] }
    }

    func cachedResult(for mutant: MutantDescriptor) -> ExecutionResult? {
        let key = MutantCacheKey.make(for: mutant)
        guard let status = result(for: key) else { return nil }
        return ExecutionResult(
            descriptor: mutant, status: status, testDuration: 0, killerTestFile: killerTestFile(for: key),
            activated: activated(for: key), fromCache: true
        )
    }

    func store(
        status: ExecutionStatus,
        for key: MutantCacheKey,
        killerTestFile: String? = nil,
        activated: Bool? = nil,
        duration: Double = 0
    ) {
        planJournal?.record(
            status: status, for: key, killerTestFile: killerTestFile, activated: activated, duration: duration
        )

        guard !noCache else { return }

        let entry = CacheEntry(
            key: key, status: status, killerTestFile: killerTestFile, activated: activated, duration: duration
        )
        apply([entry])
        journal(entry)
    }

    func load() throws {
        guard !noCache else { return }
        guard fileSystem.fileExists(storePath) else {
            apply(journaledEntries())
            return
        }

        if fileSystem.fileExists(metadataPath), try loadMetadata() == nil {
            discardUnreadable()
            return
        }

        let data = try Data(contentsOf: URL(fileURLWithPath: storePath))
        guard let loaded = try? JSONDecoder().decode([CacheEntry].self, from: data) else {
            discardUnreadable()
            return
        }
        forgetEverything()
        apply(loaded + journaledEntries())
    }

    private func apply(_ loaded: [CacheEntry]) {
        for entry in loaded {
            if let duration = entry.duration {
                durations[entry.key] = duration
            }
            guard let status = entry.status, status != .timeout else { continue }
            entries[entry.key] = status
            if let file = entry.killerTestFile {
                killerTestFiles[entry.key] = file
            }
            if let activated = entry.activated {
                activations[entry.key] = activated
            }
        }
    }

    private func journaledEntries() -> [CacheEntry] {
        JSONLines.read(CacheEntry.self, from: journalPath)
    }

    private func journal(_ entry: CacheEntry) {
        do {
            try JSONLines.append(entry, to: journalPath)
        } catch {
            journalWarning(JSONLines.failureWarning(for: journalPath, error: error))
        }
    }

    func persist() throws {
        guard !noCache else { return }

        let verdicts = entries.map {
            CacheEntry(
                key: $0.key, status: $0.value, killerTestFile: killerTestFiles[$0.key], activated: activations[$0.key],
                duration: durations[$0.key]
            )
        }
        let durationsAlone = durations.filter { entries[$0.key] == nil }.map {
            CacheEntry(key: $0.key, status: nil, killerTestFile: nil, activated: nil, duration: $0.value)
        }
        let data = try JSONEncoder().encode(verdicts + durationsAlone)
        let url = URL(fileURLWithPath: storePath)
        try fileSystem.createDirectory(url.deletingLastPathComponent())
        try data.write(to: url, options: .atomic)
        fileSystem.removeItem(journalPath)
    }

    func loadMetadata() throws -> CacheMetadata? {
        guard !noCache else { return nil }

        let url = URL(fileURLWithPath: metadataPath)
        guard fileSystem.fileExists(metadataPath) else { return nil }
        let data = try Data(contentsOf: url)
        guard
            let metadata = try? JSONDecoder().decode(CacheMetadata.self, from: data),
            metadata.formatVersion == Self.formatVersion
        else { return nil }
        return metadata
    }

    func persistMetadata(_ metadata: CacheMetadata) throws {
        guard !noCache else { return }

        var metadata = metadata
        metadata.coverage = coverage
        let data = try JSONEncoder().encode(metadata)
        let url = URL(fileURLWithPath: metadataPath)
        try fileSystem.createDirectory(url.deletingLastPathComponent())
        try data.write(to: url, options: .atomic)
    }

    func invalidate(diff: TestFileDiff) {
        guard diff.hasChanges else { return }

        let changedFiles = diff.modified.union(diff.removed)

        for (key, status) in entries {
            switch status {
            case .unviable:
                continue

            case .killed:
                guard let file = killerTestFiles[key] else {
                    forget(key)
                    continue
                }

                if changedFiles.contains(file) {
                    forget(key)
                }

            case .survived, .noCoverage, .timeout, .killedByCrash:
                forget(key)
            }
        }
    }

    private func forget(_ key: MutantCacheKey) {
        entries.removeValue(forKey: key)
        killerTestFiles.removeValue(forKey: key)
        activations.removeValue(forKey: key)
    }

    @discardableResult
    func discard(unlessMadeWith selection: CacheTestSelection) throws -> Bool {
        guard let stored = try loadMetadata(), stored.testSelection != selection, !entries.isEmpty else {
            return false
        }

        forgetEverything()
        fileSystem.removeItem(journalPath)
        return true
    }

    func changedTestFiles(current: [String: String]) throws -> TestFileDiff {
        guard let stored = try loadMetadata() else {
            return TestFileDiff(
                added: Set(current.keys),
                modified: [],
                removed: []
            )
        }

        let storedKeys = Set(stored.testFileHashes.keys)
        let currentKeys = Set(current.keys)

        let added = currentKeys.subtracting(storedKeys)
        let removed = storedKeys.subtracting(currentKeys)

        var modified: Set<String> = []
        for key in storedKeys.intersection(currentKeys) where stored.testFileHashes[key] != current[key] {
            modified.insert(key)
        }

        return TestFileDiff(added: added, modified: modified, removed: removed)
    }

    // MARK: - Private

    private func forgetEverything() {
        entries = [:]
        killerTestFiles = [:]
        activations = [:]
        durations = [:]
    }

    private func discardUnreadable() {
        forgetEverything()
        let directory = URL(fileURLWithPath: storePath).deletingLastPathComponent().path
        StandardError.write(
            "Warning: ignoring the cache at '\(directory)', which this version cannot read; "
                + "every mutant will be tested again."
        )
    }
}
