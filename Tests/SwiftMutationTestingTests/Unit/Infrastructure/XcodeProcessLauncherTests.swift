import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("XcodeProcessLauncher")
struct XcodeProcessLauncherTests {
    private let launcher = XcodeProcessLauncher()

    @Test("Given a successful executable, when launched, then returns zero exit code")
    func launchReturnsSuccessExitCode() async throws {
        let exitCode = try await launcher.launch(
            executableURL: URL(fileURLWithPath: "/usr/bin/true"),
            arguments: [],
            workingDirectoryURL: URL(fileURLWithPath: "/tmp"),
            timeout: 10
        )

        #expect(exitCode == 0)
    }

    @Test("Given a failing executable, when launched, then returns non-zero exit code")
    func launchReturnsFailureExitCode() async throws {
        let exitCode = try await launcher.launch(
            executableURL: URL(fileURLWithPath: "/usr/bin/false"),
            arguments: [],
            workingDirectoryURL: URL(fileURLWithPath: "/tmp"),
            timeout: 10
        )

        #expect(exitCode != 0)
    }

    @Test("Given echo command, when launched capturing, then output contains the argument")
    func launchCapturingReturnsStdout() async throws {
        let result = try await launcher.launchCapturing(
            ProcessRequest(
                executableURL: URL(fileURLWithPath: "/bin/echo"),
                arguments: ["hello world"],
                environment: nil,
                additionalEnvironment: [:],
                workingDirectoryURL: URL(fileURLWithPath: "/tmp"),
                timeout: 10
            )
        )

        #expect(result.exitCode == 0)
        #expect(result.output.contains("hello world"))
    }

    @Test("Given environment variables, when launched capturing, then process receives the variables")
    func launchCapturingPassesEnvironment() async throws {
        let result = try await launcher.launchCapturing(
            ProcessRequest(
                executableURL: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "echo $TEST_VAR"],
                environment: ["TEST_VAR": "expected_value"],
                additionalEnvironment: [:],
                workingDirectoryURL: URL(fileURLWithPath: "/tmp"),
                timeout: 10
            )
        )

        #expect(result.exitCode == 0)
        #expect(result.output.contains("expected_value"))
    }

    @Test("Given stderr output, when launched capturing, then stderr is included in output")
    func launchCapturingCapturesStderr() async throws {
        let result = try await launcher.launchCapturing(
            ProcessRequest(
                executableURL: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "echo error_text >&2"],
                environment: nil,
                additionalEnvironment: [:],
                workingDirectoryURL: URL(fileURLWithPath: "/tmp"),
                timeout: 10
            )
        )

        #expect(result.output.contains("error_text"))
    }

    @Test("Given long-running process and short timeout, when timeout expires, then returns minus one exit code")
    func launchTimesOutAndReturnsMinus1() async throws {
        let exitCode = try await launcher.launch(
            executableURL: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["60"],
            workingDirectoryURL: URL(fileURLWithPath: "/tmp"),
            timeout: 0.5
        )

        #expect(exitCode == -1)
    }

    @Test("Given non-existent executable, when launched, then throws")
    func launchThrowsForNonExistentExecutable() async {
        await #expect(throws: (any Error).self) {
            try await launcher.launch(
                executableURL: URL(fileURLWithPath: "/nonexistent/binary"),
                arguments: [],
                workingDirectoryURL: URL(fileURLWithPath: "/tmp"),
                timeout: 10
            )
        }
    }

    @Test("Given non-existent executable, when launchCapturing called, then throws")
    func launchCapturingThrowsForNonExistentExecutable() async {
        await #expect(throws: (any Error).self) {
            try await launcher.launchCapturing(
                ProcessRequest(
                    executableURL: URL(fileURLWithPath: "/nonexistent/binary"),
                    arguments: [],
                    environment: nil,
                    additionalEnvironment: [:],
                    workingDirectoryURL: URL(fileURLWithPath: "/tmp"),
                    timeout: 10
                )
            )
        }
    }

    @Test("Given long-running process and short timeout, when launchCapturing times out, then returns minus one")
    func launchCapturingTimesOut() async throws {
        let result = try await launcher.launchCapturing(
            ProcessRequest(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["60"],
                environment: nil,
                additionalEnvironment: [:],
                workingDirectoryURL: URL(fileURLWithPath: "/tmp"),
                timeout: 0.5
            )
        )

        #expect(result.exitCode == -1)
    }

    @Test("Given task is cancelled while launch running, then the process stops and the run is cancelled")
    func cancelledLaunchTerminatesProcess() async throws {
        let task = Task {
            try await launcher.launch(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["60"],
                workingDirectoryURL: URL(fileURLWithPath: "/tmp"),
                timeout: 60
            )
        }

        try await Task.sleep(for: .milliseconds(100))
        task.cancel()

        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("Given additionalEnvironment, when launched capturing, then process receives merged variable")
    func launchCapturingMergesAdditionalEnvironment() async throws {
        let result = try await launcher.launchCapturing(
            ProcessRequest(
                executableURL: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "echo $EXTRA_VAR"],
                environment: nil,
                additionalEnvironment: ["EXTRA_VAR": "merged_value"],
                workingDirectoryURL: URL(fileURLWithPath: "/tmp"),
                timeout: 10
            )
        )

        #expect(result.exitCode == 0)
        #expect(result.output.contains("merged_value"))
    }

    @Test("Given task is cancelled while launchCapturing running, then the process stops and the run is cancelled")
    func cancelledLaunchCapturingTerminatesProcess() async throws {
        let task = Task {
            try await launcher.launchCapturing(
                ProcessRequest(
                    executableURL: URL(fileURLWithPath: "/bin/sleep"),
                    arguments: ["60"],
                    environment: nil,
                    additionalEnvironment: [:],
                    workingDirectoryURL: URL(fileURLWithPath: "/tmp"),
                    timeout: 60
                )
            )
        }

        try await Task.sleep(for: .milliseconds(100))
        task.cancel()

        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("Given a run cancelled before its process exists, when it times out, then nothing is signalled")
    func aTimeoutWithoutAProcessSignalsNothing() async throws {
        let kill = RecordingKill()

        XcodeProcessLauncher.terminate(
            pid: 0, escalation: TimeoutEscalation(gracePeriod: 0, kill: kill.asKill), kill: kill.asKill)
        try await Task.sleep(for: .milliseconds(50))

        #expect(kill.recorded.isEmpty)
    }

    @Test("Given a running process, when it times out, then its group is asked to stop and then killed")
    func aTimeoutSignalsTheProcessGroupTwice() async throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        defer { child.terminate() }
        let pid = child.processIdentifier

        let kill = RecordingKill()

        XcodeProcessLauncher.terminate(
            pid: pid, escalation: TimeoutEscalation(gracePeriod: 0, kill: kill.asKill), kill: kill.asKill)

        #expect(kill.recorded.first == SentSignal(pid: -pid, signal: SIGTERM))

        for _ in 0 ..< 100 where kill.recorded.count < 2 {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(kill.recorded == [SentSignal(pid: -pid, signal: SIGTERM), SentSignal(pid: -pid, signal: SIGKILL)])
    }

    @Test("Given a timed-out process that exits, when the grace period would elapse, then no SIGKILL follows")
    func aProcessThatExitsIsNotKilledLater() async throws {
        let kill = RecordingKill()
        let escalation = TimeoutEscalation(gracePeriod: 0.1, kill: kill.asKill)

        XcodeProcessLauncher.terminate(pid: 999_999, escalation: escalation, kill: kill.asKill)
        escalation.processTerminated()
        try await Task.sleep(for: .milliseconds(300))

        #expect(kill.recorded == [SentSignal(pid: -999_999, signal: SIGTERM)])
    }

    @Test("Given descendants outside the process group, when it times out, then they are stopped and killed first")
    func aTimeoutKillsDetachedDescendants() {
        let kill = RecordingKill()
        let escalation = TimeoutEscalation(gracePeriod: 60, kill: kill.asKill)
        var snapshots = [[Int32(50), 51]]

        XcodeProcessLauncher.terminate(
            pid: 999_999, escalation: escalation, kill: kill.asKill,
            detachedDescendants: { _ in snapshots.isEmpty ? [] : snapshots.removeFirst() }
        )
        escalation.processTerminated()

        #expect(
            kill.recorded == [
                SentSignal(pid: 50, signal: SIGSTOP), SentSignal(pid: 51, signal: SIGSTOP),
                SentSignal(pid: 50, signal: SIGKILL), SentSignal(pid: 51, signal: SIGKILL),
                SentSignal(pid: -999_999, signal: SIGTERM),
            ]
        )
    }

    @Test("Given a detached descendant spawned while others are stopped, when it times out, then it is killed too")
    func aTimeoutKillsDescendantsSpawnedDuringTheStop() {
        let kill = RecordingKill()
        let escalation = TimeoutEscalation(gracePeriod: 60, kill: kill.asKill)
        var snapshots = [[Int32(50)], [50, 60], [50, 60]]

        XcodeProcessLauncher.terminate(
            pid: 999_999, escalation: escalation, kill: kill.asKill,
            detachedDescendants: { _ in snapshots.isEmpty ? [] : snapshots.removeFirst() }
        )
        escalation.processTerminated()

        #expect(
            kill.recorded == [
                SentSignal(pid: 50, signal: SIGSTOP), SentSignal(pid: 60, signal: SIGSTOP),
                SentSignal(pid: 50, signal: SIGKILL), SentSignal(pid: 60, signal: SIGKILL),
                SentSignal(pid: -999_999, signal: SIGTERM),
            ]
        )
    }
}
