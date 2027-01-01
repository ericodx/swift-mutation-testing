import Foundation

struct TestReference: Hashable, Sendable, Codable {
    let library: TestingFramework
    let id: String

    var module: String? {
        let prefix = id.prefix { $0 != "." && $0 != "/" }
        return prefix.count < id.count && id[id.index(id.startIndex, offsetBy: prefix.count)] == "."
            ? String(prefix) : nil
    }
}

struct TestCoverage: Sendable, Codable, Equatable {
    var sites: [String: [TestReference]] = [:]
    var outside: Set<String> = []
    var measured: Set<String> = []

    var isEmpty: Bool { sites.isEmpty && outside.isEmpty }

    static func sites(of mutants: [MutantDescriptor]) -> Set<String> {
        Set(mutants.filter(\.isSchematizable).compactMap { key(for: $0) })
    }

    func covers(_ keys: Set<String>) -> Bool {
        keys.isSubset(of: measured)
    }
    func updated(with newer: TestCoverage) -> TestCoverage {
        var updated = TestCoverage(
            sites: sites.filter { !newer.measured.contains($0.key) },
            outside: outside.subtracting(newer.measured),
            measured: measured.union(newer.measured)
        )
        updated.sites.merge(newer.sites) { $1 }
        updated.outside.formUnion(newer.outside)
        return updated
    }

    static func key(for mutant: MutantDescriptor) -> String? {
        mutant.functionBodyStart.map { key(suffix: SupportDeclarations.suffix(for: mutant.filePath), site: $0) }
    }

    static func key(suffix: String, site: Int) -> String {
        "\(suffix):\(site)"
    }

    enum Reach: Sendable, Equatable {
        case unreached
        case unknown
        case tests([TestReference])
    }

    func reach(of mutant: MutantDescriptor) -> Reach {
        guard let key = Self.key(for: mutant), measured.contains(key) else { return .unknown }
        if outside.contains(key) { return .unknown }
        guard let tests = sites[key] else { return .unreached }
        return .tests(tests)
    }

    mutating func merge(_ other: TestCoverage) {
        sites.merge(other.sites) { Array(Set($0 + $1)).sorted { $0.id < $1.id } }
        outside.formUnion(other.outside)
        measured.formUnion(other.measured)
    }

    func resolvingTargets(identifiers: [String], targets: Set<String>) -> TestCoverage {
        var resolved = self
        for (key, tests) in sites {
            var seen: Set<TestReference> = []
            resolved.sites[key] = tests.flatMap { test -> [TestReference] in
                guard test.id.hasPrefix("/") else { return [test] }
                let path = test.id.dropFirst()
                var found: [String] = []
                for identifier in identifiers {
                    guard let slash = identifier.firstIndex(of: "/") else { continue }
                    let rest = identifier[identifier.index(after: slash)...]
                    let target = String(identifier[..<slash])
                    if path.isEmpty || rest == path || rest.hasPrefix(path + "/"), !found.contains(target) {
                        found.append(target)
                    }
                }
                if found.isEmpty, targets.count == 1, let only = targets.first { found = [only] }
                return found.map { TestReference(library: test.library, id: path.isEmpty ? $0 : $0 + test.id) }
            }.filter { seen.insert($0).inserted }
        }
        return resolved
    }
}

struct CoverageOutputParser: Sendable {
    init(xcodeTargets: [String: String]? = nil, xctestListing: [String]? = nil) {
        self.xcodeTargets = xcodeTargets
        var qualified: [String: [String]] = [:]
        for id in xctestListing ?? [] {
            guard let identifier = XCTestIdentifier(id) else { continue }
            qualified[identifier.unqualified, default: []].append(id)
        }
        qualifiedXCTests = qualified
    }

    private let xcodeTargets: [String: String]?
    private let qualifiedXCTests: [String: [String]]

    func parse(_ output: String) -> TestCoverage {
        parse(output, measuring: nil).coverage
    }

    func parse(
        _ output: String, measuring library: TestingFramework?
    ) -> (coverage: TestCoverage, durations: [TestReference: Double]) {
        var intervals = library.map { Intervals(library: $0) }
        var coverage = TestCoverage()
        var seen: [String: Set<TestReference>] = [:]
        var console = XcodeConsole()

        for raw in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = xcodeTargets == nil ? raw : Substring(raw.replacingOccurrences(of: Self.barrier, with: ""))
            if let key = record(in: line) {
                if let current = console.current {
                    for test in [current] + console.alternates where seen[key, default: []].insert(test).inserted {
                        coverage.sites[key, default: []].append(test)
                    }
                } else {
                    coverage.outside.insert(key)
                }
            } else {
                var alternates: [TestReference] = []
                if let boundary = boundary(
                    in: line, console: &console, intervals: &intervals, alternates: &alternates
                ) {
                    console.current = boundary
                    console.alternates = alternates
                }
            }
        }

        for key in coverage.outside where coverage.sites[key] == nil {
            coverage.sites[key] = []
        }
        return (coverage, intervals?.durations ?? [:])
    }

    // MARK: - Private

    private struct Intervals {
        let library: TestingFramework
        var seen: Set<TestReference> = []
        var starts: [TestReference: (id: String, time: Double)] = [:]
        var durations: [TestReference: Double] = [:]

        mutating func start(_ test: TestReference, id: String, time: Double?) {
            guard seen.insert(test).inserted, let time, time.isFinite else {
                invalidate(test)
                return
            }
            starts[test] = (id, time)
        }

        mutating func end(_ test: TestReference, id: String, time: Double?) {
            guard let start = starts.removeValue(forKey: test), start.id == id, let time,
                time > start.time, (time - start.time).isFinite
            else {
                invalidate(test)
                return
            }
            durations[test] = time - start.time
        }

        mutating func invalidate(_ test: TestReference) {
            seen.insert(test)
            starts[test] = nil
            durations[test] = nil
        }
    }

    private struct XcodeConsole {
        var current: TestReference?
        var alternates: [TestReference] = []
        var bundle: String?
        var suites: [String?] = []
    }

    private static let marker = SupportDeclarations.reachedMarker + " "
    private static let xctestStarted = "Test Case '-["
    private static let xctestCase = "Test Case '"
    private static let barrier = "XCTestOutputBarrier"
    private static let bundlePrefix = "Test Suite '"
    private static let suiteStarted = "◇ Suite "
    private static let testStarted = "◇ Test "
    private static let ended = ["✔ ", "✘ ", "⏭ "]
    private static let endings = [" passed after ", " failed after ", " skipped"]

    private func record(in line: Substring) -> String? {
        guard line.hasPrefix(Self.marker) else { return nil }
        return String(line.dropFirst(Self.marker.count))
    }

    private func boundary(
        in line: Substring, console: inout XcodeConsole, intervals: inout Intervals?, alternates: inout [TestReference]
    ) -> TestReference?? {
        if line.hasPrefix(Self.xctestStarted) {
            return xctestBoundary(in: line, console: console, intervals: &intervals)
        }
        if line.hasPrefix(Self.xctestCase) {
            return linuxXCTestBoundary(in: line, intervals: &intervals, alternates: &alternates)
        }
        guard let xcodeTargets else {
            return line.first == "{" ? swiftTestingBoundary(in: line, intervals: &intervals) : nil
        }
        return consoleBoundary(in: line, targets: xcodeTargets, console: &console)
    }

    private func xctestBoundary(
        in line: Substring, console: XcodeConsole, intervals: inout Intervals?
    ) -> TestReference?? {
        let inner = line.dropFirst(Self.xctestStarted.count)
        guard let close = inner.range(of: "]'") else { return nil }
        let parts = inner[..<close.lowerBound].split(separator: " ", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let remainder = inner[close.upperBound...]
        if intervals?.library == .xctest {
            let test = TestReference(library: .xctest, id: "\(parts[0])/\(parts[1])")
            if remainder == " started." {
                intervals?.start(test, id: test.id, time: 0)
            } else {
                intervals?.end(test, id: test.id, time: Self.xctestSeconds(remainder))
            }
        }
        guard remainder.hasPrefix(" started") else { return .some(nil) }
        guard let targets = xcodeTargets else {
            return .some(TestReference(library: .xctest, id: "\(parts[0])/\(parts[1])"))
        }
        let qualified = parts[0].split(separator: ".", maxSplits: 1)
        let module = String(qualified[0])
        let target = targets[module] ?? console.bundle ?? module
        let type = qualified.count == 2 ? qualified[1] : qualified[0]
        return .some(TestReference(library: .xctest, id: "\(target)/\(type)/\(parts[1])"))
    }

    private func linuxXCTestBoundary(
        in line: Substring, intervals: inout Intervals?, alternates: inout [TestReference]
    ) -> TestReference?? {
        let inner = line.dropFirst(Self.xctestCase.count)
        guard let close = inner.firstIndex(of: "'"), let dot = inner[..<close].lastIndex(of: ".") else { return nil }
        let type = inner[..<dot]
        let method = inner[inner.index(after: dot) ..< close]
        guard !type.isEmpty, !method.isEmpty, !type.contains(" "), !method.contains(" ") else { return nil }
        let remainder = inner[inner.index(after: close)...]
        let unqualified = "\(type)/\(method)"
        let references = (qualifiedXCTests[unqualified] ?? [unqualified]).map {
            TestReference(library: .xctest, id: $0)
        }
        guard let first = references.first else { return nil }
        if intervals?.library == .xctest {
            for test in references {
                if remainder.hasPrefix(" started") {
                    intervals?.start(test, id: test.id, time: 0)
                } else {
                    intervals?.end(test, id: test.id, time: Self.xctestSeconds(remainder))
                }
            }
        }
        guard remainder.hasPrefix(" started") else { return .some(nil) }
        alternates = Array(references.dropFirst())
        return .some(first)
    }

    private static func xctestSeconds(_ text: Substring) -> Double? {
        guard let match = text.wholeMatch(of: #/ passed \(([0-9]+(?:\.[0-9]+)?) seconds\)\.?/#),
            let seconds = Double(match.1)
        else { return nil }
        guard seconds == 0 else { return seconds }
        return match.1.contains(".") ? 0.001 : nil
    }

    private func consoleBoundary(
        in line: Substring, targets: [String: String], console: inout XcodeConsole
    ) -> TestReference?? {
        if line.hasPrefix(Self.bundlePrefix) {
            updateBundle(from: line.dropFirst(Self.bundlePrefix.count), targets: targets, console: &console)
            return nil
        }
        if line.hasPrefix(Self.suiteStarted) {
            console.suites.append(Self.name(of: line.dropFirst(Self.suiteStarted.count), function: false))
            return nil
        }
        if line.hasPrefix(Self.testStarted) {
            let name = line.dropFirst(Self.testStarted.count)
            guard name.hasSuffix(" started."), name != "run started.", !name.hasPrefix("case ") else { return nil }
            var path = console.suites.prefix { $0 != nil }.compactMap { $0 }
            if path.count == console.suites.count, let test = Self.name(of: name, function: true) {
                path.append(test)
            }
            let id = path.isEmpty ? (console.bundle ?? "/") : (console.bundle ?? "") + "/" + path.joined(separator: "/")
            return .some(TestReference(library: .swiftTesting, id: id))
        }
        guard let mark = Self.ended.first(where: { line.hasPrefix($0) }) else { return nil }
        let rest = line.dropFirst(mark.count)
        if rest.hasPrefix("Suite ") {
            if !console.suites.isEmpty { console.suites.removeLast() }
            return nil
        }
        guard rest.hasPrefix("Test "), !rest.hasPrefix("Test case "),
            Self.endings.contains(where: { rest.contains($0) })
        else { return nil }
        return .some(nil)
    }

    private func updateBundle(from rest: Substring, targets: [String: String], console: inout XcodeConsole) {
        guard let close = rest.range(of: ".xctest'") else { return }
        let remainder = rest[close.upperBound...]
        if remainder.hasPrefix(" started") {
            let bundle = String(rest[..<close.lowerBound])
            console.bundle = targets[bundle] ?? bundle
        } else if remainder.hasPrefix(" passed") || remainder.hasPrefix(" failed") {
            console.bundle = nil
        }
    }

    private static func name(of text: Substring, function: Bool) -> String? {
        guard !text.hasPrefix("\"") else { return nil }
        let name = String(text.prefix { $0 != " " })
        guard !name.isEmpty, text.dropFirst(name.count) == " started.", name.hasSuffix(")") == function
        else { return nil }
        return name
    }

    private func swiftTestingBoundary(in line: Substring, intervals: inout Intervals?) -> TestReference?? {
        guard
            let event = try? JSONDecoder().decode(SwiftTestingEvent.self, from: Data(line.utf8)), event.kind == "event",
            let testID = event.payload.testID, let test = Self.testID(withoutLocation: testID)
        else { return nil }

        let reference = TestReference(library: .swiftTesting, id: test)
        if intervals?.library == .swiftTesting, test.hasSuffix(")") {
            switch event.payload.kind {
            case "testStarted": intervals?.start(reference, id: testID, time: event.payload.instant?.absolute)
            case "testEnded": intervals?.end(reference, id: testID, time: event.payload.instant?.absolute)
            case "testSkipped": intervals?.invalidate(reference)
            default: break
            }
        }

        switch event.payload.kind {
        case "testStarted": return .some(reference)
        case "testEnded": return .some(nil)
        default: return nil
        }
    }

    static func testID(withoutLocation id: String) -> String? {
        let parts = id.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        if parts.last.map({ $0.contains(".swift:") }) == true {
            return parts.dropLast().joined(separator: "/")
        }
        return id
    }
}

extension TestCoverage? {
    func reaching(_ mutant: MutantDescriptor) -> [TestReference]? {
        guard case .tests(let tests) = self?.reach(of: mutant), !tests.isEmpty else { return nil }
        return tests
    }
}

private struct SwiftTestingEvent: Decodable {
    let kind: String
    let payload: Payload

    struct Payload: Decodable {
        let kind: String
        let testID: String?
        let instant: Instant?
    }

    struct Instant: Decodable {
        let absolute: Double?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: InstantKey.self)
            absolute = try? container.decode(Double.self, forKey: .absolute)
        }
    }
}

private enum InstantKey: String, CodingKey {
    case absolute
}
