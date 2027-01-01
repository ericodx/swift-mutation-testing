#if canImport(Darwin)
    import Darwin
    import Foundation
    import Testing

    @testable import SwiftMutationTesting

    @Suite("DarwinProcessInspector")
    struct DarwinProcessInspectorTests {

        @Test("Given the process table cannot be read, when all processes are listed, then there are none")
        func allIsEmptyWhenTheTableCannotBeRead() {
            let failing: SystemCalls.Sysctl = { _, _, _, _, _, _ in -1 }

            #expect(DarwinProcessInspector(sysctl: failing).all().isEmpty)
        }

        @Test("Given the process table cannot be sized, when descendants are asked for, then there are none")
        func aTableThatCannotBeSizedHasNoDescendants() {
            let failing: SystemCalls.Sysctl = { _, _, _, _, _, _ in -1 }

            #expect(DarwinProcessInspector(sysctl: failing).descendants(of: 2).isEmpty)
        }

        @Test(
            "Given the process table cannot be read after sizing, when descendants are asked for, then there are none")
        func aTableThatCannotBeReadHasNoDescendants() {
            var calls = 0
            let failingOnRead: SystemCalls.Sysctl = { _, _, _, size, _, _ in
                calls += 1
                guard calls == 1 else {
                    errno = EPERM
                    return -1
                }
                size?.pointee = MemoryLayout<kinfo_proc>.stride * 4
                return 0
            }

            #expect(DarwinProcessInspector(sysctl: failingOnRead).descendants(of: 2).isEmpty)
            #expect(calls == 2)
        }

        @Test("Given the table grows between sizing and reading, when descendants are asked for, then they are found")
        func aTableThatGrowsIsReadAgain() {
            var reads = 0
            let growing: SystemCalls.Sysctl = { _, _, buffer, size, _, _ in
                let stride = MemoryLayout<kinfo_proc>.stride
                guard let buffer else {
                    size?.pointee = stride * 2
                    return 0
                }
                reads += 1
                guard reads > 1 else {
                    errno = ENOMEM
                    return -1
                }
                let procs = buffer.bindMemory(to: kinfo_proc.self, capacity: 2)
                procs[0].kp_proc.p_pid = 10
                procs[0].kp_eproc.e_ppid = 2
                procs[1].kp_proc.p_pid = 11
                procs[1].kp_eproc.e_ppid = 10
                size?.pointee = stride * 2
                return 0
            }

            #expect(DarwinProcessInspector(sysctl: growing).descendants(of: 2) == [10, 11])
            #expect(reads == 2)
        }

        @Test(
            "Given the process table keeps outgrowing the buffer, when descendants are asked for, then reading gives up"
        )
        func aTableThatKeepsGrowingGivesUp() {
            var reads = 0
            let alwaysGrowing: SystemCalls.Sysctl = { _, _, buffer, size, _, _ in
                guard buffer != nil else {
                    size?.pointee = MemoryLayout<kinfo_proc>.stride * 2
                    return 0
                }
                reads += 1
                errno = ENOMEM
                return -1
            }

            #expect(DarwinProcessInspector(sysctl: alwaysGrowing).descendants(of: 2).isEmpty)
            #expect(reads == 3)
        }

        @Test(
            "Given descendants in and out of the process group, when detached ones are asked for, then only those outside"
        )
        func detachedDescendantsAreOutsideTheGroup() {
            let table: SystemCalls.Sysctl = { _, _, buffer, size, _, _ in
                let stride = MemoryLayout<kinfo_proc>.stride
                guard let buffer else {
                    size?.pointee = stride * 3
                    return 0
                }
                let procs = buffer.bindMemory(to: kinfo_proc.self, capacity: 3)
                procs[0].kp_proc.p_pid = 10
                procs[0].kp_eproc.e_ppid = 2
                procs[0].kp_eproc.e_pgid = 2
                procs[1].kp_proc.p_pid = 11
                procs[1].kp_eproc.e_ppid = 2
                procs[1].kp_eproc.e_pgid = 11
                procs[2].kp_proc.p_pid = 12
                procs[2].kp_eproc.e_ppid = 11
                procs[2].kp_eproc.e_pgid = 11
                size?.pointee = stride * 3
                return 0
            }
            let inspector = DarwinProcessInspector(sysctl: table)

            #expect(Set(inspector.descendants(of: 2)) == [10, 11, 12])
            #expect(Set(inspector.detachedDescendants(of: 2)) == [11, 12])
        }

        @Test("Given a KERN_PROCARGS2 buffer, when parsed, then argv comes back without the path or environment")
        func parsesArgvFromTheBuffer() {
            let buffer = procargs(
                executable: "/bin/tool", arguments: ["tool", "--flag", "value"], environment: ["A=1"])

            #expect(DarwinProcessInspector.parse(buffer) == ["tool", "--flag", "value"])
        }

        @Test("Given a buffer too short to hold argc, when parsed, then nothing is returned")
        func aTruncatedBufferYieldsNothing() {
            #expect(DarwinProcessInspector.parse([1, 0]) == nil)
        }

        @Test("Given a buffer that ends before argc arguments, when parsed, then the arguments present are returned")
        func aBufferShortOfArgumentsYieldsWhatItHas() {
            var buffer = procargs(executable: "/bin/tool", arguments: ["tool"], environment: [])
            buffer.replaceSubrange(0 ..< 4, with: withUnsafeBytes(of: Int32(5)) { Array($0) })

            #expect(DarwinProcessInspector.parse(buffer) == ["tool"])
        }

        @Test("Given an argument that is not UTF-8, when parsed, then it comes back empty and the others intact")
        func anArgumentThatIsNotTextIsEmpty() {
            var buffer = withUnsafeBytes(of: Int32(2)) { Array($0) }
            buffer += Array("/bin/tool".utf8) + [0, 0]
            buffer += Array("tool".utf8) + [0]
            buffer += [0xFF, 0xFE, 0]

            #expect(DarwinProcessInspector.parse(buffer) == ["tool", ""])
        }

        @Test("Given the buffer size cannot be queried, when arguments are read, then nothing is returned")
        func anUnsizableBufferYieldsNothing() {
            let failing: SystemCalls.Sysctl = { _, _, _, _, _, _ in -1 }

            #expect(DarwinProcessInspector(sysctl: failing).arguments(of: 2) == nil)
        }

        @Test("Given the buffer cannot be read after sizing, when arguments are read, then nothing is returned")
        func anUnreadableBufferYieldsNothing() {
            var calls = 0
            let failingOnRead: SystemCalls.Sysctl = { _, _, _, size, _, _ in
                calls += 1
                guard calls == 1 else { return -1 }
                size?.pointee = 64
                return 0
            }

            #expect(DarwinProcessInspector(sysctl: failingOnRead).arguments(of: 2) == nil)
            #expect(calls == 2)
        }

        // MARK: - Private

        private func procargs(executable: String, arguments: [String], environment: [String]) -> [UInt8] {
            var buffer = withUnsafeBytes(of: Int32(arguments.count)) { Array($0) }
            buffer += Array(executable.utf8) + [0, 0, 0]
            for entry in arguments + environment {
                buffer += Array(entry.utf8) + [0]
            }
            return buffer
        }
    }
#endif
