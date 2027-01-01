import Foundation

struct ProcessEntry: Sendable, Equatable {
    let pid: pid_t
    let parentPID: pid_t
    let groupID: pid_t
}

protocol ProcessInspecting: Sendable {
    func snapshot() -> [ProcessEntry]
    func arguments(of pid: pid_t) -> [String]?
}

extension ProcessInspecting {

    func descendants(of pid: pid_t) -> [pid_t] {
        descendantEntries(of: pid).map(\.pid)
    }

    func detachedDescendants(of pid: pid_t) -> [pid_t] {
        descendantEntries(of: pid).filter { $0.groupID != pid }.map(\.pid)
    }

    func all() -> [pid_t] {
        snapshot().map(\.pid).filter { $0 > 1 }
    }

    // MARK: - Private

    private func descendantEntries(of pid: pid_t) -> [ProcessEntry] {
        guard pid > 1 else { return [] }

        var childrenByParent: [pid_t: [ProcessEntry]] = [:]
        for entry in snapshot() where entry.pid > 1 {
            childrenByParent[entry.parentPID, default: []].append(entry)
        }

        var found: [ProcessEntry] = []
        var seen: Set<pid_t> = [pid]
        var pending = childrenByParent[pid] ?? []

        while let next = pending.popLast() {
            guard seen.insert(next.pid).inserted else { continue }
            found.append(next)
            pending.append(contentsOf: childrenByParent[next.pid] ?? [])
        }

        return found
    }
}
