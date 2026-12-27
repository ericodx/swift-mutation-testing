enum InconclusiveReason: String, CaseIterable, Sendable {
    case timeout
    case activationUnknown
    case notActivated
}

extension ExecutionResult {
    var inconclusiveReasons: [InconclusiveReason] {
        guard status.isKill || status == .timeout else { return [] }

        var reasons: [InconclusiveReason] = []
        if status == .timeout { reasons.append(.timeout) }
        switch activated {
        case nil: reasons.append(.activationUnknown)
        case .some(false): reasons.append(.notActivated)
        case .some(true): break
        }
        return reasons
    }
}
