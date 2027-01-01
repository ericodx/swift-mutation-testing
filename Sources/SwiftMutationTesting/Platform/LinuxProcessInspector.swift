import Foundation

struct LinuxProcessInspector: ProcessInspecting {

    let root: URL

    init(root: URL = URL(fileURLWithPath: "/proc", isDirectory: true)) {
        self.root = root
    }

    func snapshot() -> [ProcessEntry] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.compactMap { name in
            guard let pid = pid_t(name), let stat = contents(of: pid, "stat") else { return nil }
            return Self.entry(of: pid, stat: stat)
        }
    }

    func arguments(of pid: pid_t) -> [String]? {
        guard let cmdline = contents(of: pid, "cmdline") else { return nil }
        var arguments = cmdline.split(separator: "\u{0}", omittingEmptySubsequences: false).map(String.init)
        if arguments.last == "" { arguments.removeLast() }
        return arguments
    }

    static func entry(of pid: pid_t, stat: String) -> ProcessEntry? {
        guard let close = stat.lastIndex(of: ")") else { return nil }
        let fields = stat[stat.index(after: close)...].split(separator: " ")
        guard fields.count >= 3, let parent = pid_t(fields[1]), let group = pid_t(fields[2]) else { return nil }
        return ProcessEntry(pid: pid, parentPID: parent, groupID: group)
    }

    // MARK: - Private

    private func contents(of pid: pid_t, _ name: String) -> String? {
        let url = root.appendingPathComponent("\(pid)").appendingPathComponent(name)
        guard let data = FileManager.default.contents(atPath: url.path) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
