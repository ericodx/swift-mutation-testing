#if canImport(Darwin)
    import Darwin
    import Foundation

    struct DarwinProcessInspector: ProcessInspecting, @unchecked Sendable {

        init(sysctl: @escaping SystemCalls.Sysctl = Darwin.sysctl) {
            self.sysctl = sysctl
        }

        private let sysctl: SystemCalls.Sysctl
        private static let snapshotAttempts = 3

        func snapshot() -> [ProcessEntry] {
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
            let stride = MemoryLayout<kinfo_proc>.stride

            for _ in 0 ..< Self.snapshotAttempts {
                var size = 0
                guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }

                let capacity = size / stride + size / stride / 8 + 16
                var procs = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
                size = capacity * stride

                if sysctl(&mib, 4, &procs, &size, nil, 0) == 0 {
                    return (0 ..< size / stride).map {
                        ProcessEntry(
                            pid: procs[$0].kp_proc.p_pid,
                            parentPID: procs[$0].kp_eproc.e_ppid,
                            groupID: procs[$0].kp_eproc.e_pgid
                        )
                    }
                }

                guard errno == ENOMEM else { return [] }
            }

            return []
        }

        func arguments(of pid: pid_t) -> [String]? {
            var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
            var size = 0

            guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }

            var buffer = [UInt8](repeating: 0, count: size)

            guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }

            return Self.parse(Array(buffer.prefix(size)))
        }

        static func parse(_ buffer: [UInt8]) -> [String]? {
            let countSize = MemoryLayout<Int32>.size

            guard buffer.count > countSize else { return nil }

            let count = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
            var index = countSize

            while index < buffer.count, buffer[index] != 0 { index += 1 }
            while index < buffer.count, buffer[index] == 0 { index += 1 }

            var arguments: [String] = []

            while arguments.count < count, index < buffer.count {
                let start = index
                while index < buffer.count, buffer[index] != 0 { index += 1 }
                arguments.append(String(bytes: buffer[start ..< index], encoding: .utf8) ?? "")
                index += 1
            }

            return arguments
        }
    }
#endif
