struct DiagnosticsProgressReporter: Sendable, ProgressReporter {
    func report(_ event: RunnerEvent) async {
        switch event {
        case .mutantFinished(let descriptor, let status, _, _):
            if let line = Self.line(for: descriptor, status: status) {
                StandardOutput.write(line)
            }

        case .loadedFromCache(let results):
            for result in results {
                if let line = Self.line(for: result.descriptor, status: result.status) {
                    StandardOutput.write(line)
                }
            }

        default:
            break
        }
    }

    static func line(for descriptor: MutantDescriptor, status: ExecutionStatus) -> String? {
        let verdict: String
        switch status {
        case .survived: verdict = "Mutant survived"
        case .noCoverage: verdict = "Mutant not covered by any test"
        case .killed, .killedByCrash, .timeout, .unviable: return nil
        }
        let location = "\(descriptor.filePath):\(descriptor.line):\(descriptor.column)"
        let change = singleLine(descriptor.description)
        return "\(location): warning: \(verdict) [\(descriptor.operatorIdentifier)]: \(change)"
    }

    // MARK: - Private

    private static func singleLine(_ text: String) -> String {
        ["error:", "warning:", "note:"].reduce(text.split(whereSeparator: \.isNewline).joined(separator: " ")) {
            $0.replacingOccurrences(of: $1, with: String($1.dropLast()))
        }
    }
}
