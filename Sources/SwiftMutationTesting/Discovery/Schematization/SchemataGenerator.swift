import SwiftSyntax

struct SchemataGenerator: Sendable {
    private typealias Entry = (index: Int, point: MutationPoint)
    private typealias ScopeGroup = (scope: FunctionBodyScope, mutations: [Entry])
    private typealias SwitchCase = (id: String, statements: String)

    func generate(
        source: ParsedSource, mutations: [(index: Int, point: MutationPoint)], importStyle: ImportStyle = .implicit
    ) -> SchemaGeneration {
        let grouped = groupByScope(mutations, in: source.functionScopes)
        var discarded = grouped.discarded
        var bytes = Array(source.file.content.utf8)
        var edits = Edits()

        for group in grouped.groups {
            discarded += apply(group, to: &bytes, edits: &edits, path: source.file.path)
        }

        guard !edits.isEmpty else {
            return SchemaGeneration(content: source.file.content, discarded: discarded)
        }

        let content = String(decoding: bytes, as: UTF8.self)
        return SchemaGeneration(
            content: SupportDeclarations.appended(
                to: content, path: source.file.path, syntax: source.syntax, style: importStyle
            ),
            discarded: discarded
        )
    }

    struct Edits {
        private var starts: [Int] = []
        private var runningTotals: [Int] = []

        var isEmpty: Bool { starts.isEmpty }

        func current(_ originalOffset: Int) -> Int {
            var low = 0
            var high = starts.count
            while low < high {
                let middle = (low + high) / 2
                if starts[middle] < originalOffset { high = middle } else { low = middle + 1 }
            }
            guard low < starts.count, let total = runningTotals.last else { return originalOffset }
            let before = low == 0 ? 0 : runningTotals[low - 1]
            return originalOffset + (total - before)
        }

        mutating func record(start: Int, delta: Int) {
            starts.append(start)
            runningTotals.append((runningTotals.last ?? 0) + delta)
        }
    }

    // MARK: - Private

    private func groupByScope(
        _ mutations: [Entry], in scopes: FunctionBodyScopes
    ) -> (groups: [ScopeGroup], discarded: [MutationPoint]) {
        var groupedByScope: [Int: ScopeGroup] = [:]
        var discarded: [MutationPoint] = []

        for entry in mutations {
            guard let scope = scopes.innermostScope(containing: entry.point.utf8Offset) else {
                discarded.append(entry.point)
                continue
            }

            groupedByScope[scope.bodyStartOffset, default: (scope: scope, mutations: [])].mutations.append(entry)
        }

        let groups = groupedByScope.values.sorted { $0.scope.bodyStartOffset > $1.scope.bodyStartOffset }
        return (groups, discarded)
    }

    private func apply(
        _ group: ScopeGroup, to bytes: inout [UInt8], edits: inout Edits, path: String
    ) -> [MutationPoint] {
        let scope = group.scope
        guard
            let replacementRange = mappedRange(scope.replacementRange, edits: edits, in: bytes),
            let statementsRange = mappedRange(scope.statementsRange, edits: edits, in: bytes),
            let originalStatements = String(bytes: bytes[statementsRange], encoding: .utf8)
        else {
            return group.mutations.map(\.point)
        }

        let statementBytes = Array(bytes[statementsRange])
        let (cases, discarded) = buildCases(
            for: group.mutations, in: statementBytes, statementsStart: statementsRange.lowerBound, edits: edits
        )
        guard !cases.isEmpty else { return discarded }

        let switchBody = buildSwitchBody(
            cases: cases, defaultStatements: originalStatements, scope: scope, path: path
        )
        bytes.replaceSubrange(replacementRange, with: switchBody.utf8)
        edits.record(start: scope.bodyStartOffset, delta: switchBody.utf8.count - replacementRange.count)
        return discarded
    }

    private func mappedRange(_ originalRange: Range<Int>, edits: Edits, in bytes: [UInt8]) -> Range<Int>? {
        let start = edits.current(originalRange.lowerBound)
        let end = edits.current(originalRange.upperBound)
        guard UTF8Splice.isRange(from: start, to: end, in: bytes) else { return nil }
        return start ..< end
    }

    private func buildCases(
        for mutations: [Entry], in statementBytes: [UInt8], statementsStart: Int, edits: Edits
    ) -> (cases: [SwitchCase], discarded: [MutationPoint]) {
        var cases: [SwitchCase] = []
        var discarded: [MutationPoint] = []

        for entry in mutations.sorted(by: { $0.index < $1.index }) {
            // A mutation can span a closure whose statements have already grown into a switch.
            let start = entry.point.utf8Offset
            let end = start + entry.point.originalText.utf8.count
            guard
                let mutated = UTF8Splice.replacing(
                    from: edits.current(start) - statementsStart,
                    to: edits.current(end) - statementsStart,
                    in: statementBytes,
                    with: entry.point.mutatedText
                )
            else {
                discarded.append(entry.point)
                continue
            }
            cases.append((id: MutantID.make(index: entry.index), statements: mutated))
        }

        return (cases, discarded)
    }

    private func buildSwitchBody(
        cases: [SwitchCase], defaultStatements: String, scope: FunctionBodyScope, path: String
    ) -> String {
        let activation = SupportDeclarations.activationCall(for: path)
        let reached = SupportDeclarations.reachedCall(for: path, site: scope.bodyStartOffset)
        var switchBlock = "switch \(SupportDeclarations.identifier(for: path)) {\n"

        for (id, statements) in cases {
            switchBlock += "case \"\(id)\":\n\(branchBody(statements, shape: scope.shape, markerCall: activation))\n"
        }

        switchBlock += "default:\n\(branchBody(defaultStatements, shape: scope.shape, markerCall: reached))\n}"
        return scope.includesBraces ? "{\n\(switchBlock)\n}" : "\n\(switchBlock)\n"
    }

    private func branchBody(_ statements: String, shape: FunctionBodyShape, markerCall: String) -> String {
        let isBlank = statements.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        switch shape {
        case .expression where !isBlank:
            return "(\(markerCall), \(statements)\n).1"
        case .conditional(returnsValue: true):
            return "let _ = \(markerCall)\nreturn \(statements)"
        case .expression, .conditional, .statements:
            return "let _ = \(markerCall)\n\(statements)"
        }
    }
}
