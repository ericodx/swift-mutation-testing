import Foundation

enum ProcessTree {

    static let inspector: any ProcessInspecting = {
        #if canImport(Darwin)
            DarwinProcessInspector()
        #else
            LinuxProcessInspector()
        #endif
    }()

    static func descendants(of pid: pid_t) -> [pid_t] {
        inspector.descendants(of: pid)
    }

    static func detachedDescendants(of pid: pid_t) -> [pid_t] {
        inspector.detachedDescendants(of: pid)
    }

    static func all() -> [pid_t] {
        inspector.all()
    }

    static func arguments(of pid: pid_t) -> [String]? {
        inspector.arguments(of: pid)
    }

    static func isAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
