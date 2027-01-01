# Sandbox & Build

← [Schematization](05-schematization.md) | Next: [Execution →](07-execution.md)

---

## Sandbox/SandboxFactory.swift

```swift
struct SandboxFactory: Sendable {
    var warm: WarmSandboxes?

    func create(
        projectPath: String,
        schematizedFiles: [SchematizedFile]
    ) async throws -> Sandbox

    func createClean(
        projectPath: String, disablingSwiftLint: Bool = false
    ) async throws -> Sandbox

    func create(
        projectPath: String,
        mutatedFilePath: String,
        mutatedContent: String
    ) async throws -> Sandbox

    static func offCooperativePool<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value

    struct Replacements {
        let byCanonicalPath: [String: String]
        let byRelativePath: [String: String]
        var kept: Set<String>
        init(_ byCanonicalPath: [String: String], under root: String)
        var isEmpty: Bool { get }
        func content(for source: URL, relativePath: String, isSymlink: Bool) -> String?
        func unchanged(in sandboxURL: URL) -> Set<String>
    }
}
```

Creates an isolated copy of the project in `$TMPDIR/swift-mutation-testing/xmr-<pid>-<UUID>/`, where `<pid>` is the process that created it — or, with `warm` set, refreshes a kept one in `$TMPDIR/swift-mutation-testing/warm-<project key>-<slot>/` (see [WarmSandboxes](#sandboxwarmsandboxesswift)). Supports both Xcode and SPM projects. The original project is never modified.

**Three factory methods:**

| Method | Used by | Description |
|---|---|---|
| `create(projectPath:schematizedFiles:)` | `MutantExecutor`, for the schema sandbox every path of a run shares through `SchemaSandbox` | Embeds the schematized files; disables SwiftLint phases |
| `createClean(projectPath:disablingSwiftLint:)` | `IncompatibleMutantExecutor` warm sandboxes after the first, SPM and Xcode | Clean sandbox without mutations; mutated files are written directly later. The Xcode workers pass `disablingSwiftLint: true`; the SPM ones keep the default `false` |
| `create(projectPath:mutatedFilePath:mutatedContent:)` | `IncompatibleMutantExecutor.runXcodeCold`, for an Xcode reproduction | Writes a single mutated file; SwiftLint phases are left as they are |

**Copy strategy:**

```mermaid
flowchart TD
    ITEM["directory entry<br>relative path built on the way down"] --> CACHE{"cache directory or cache symlink?"}
    CACHE -- ".swift-mutation-testing-cache" --> DROP["skip"]
    CACHE -- no --> KIND{"directory and not a symlink?"}
    KIND -- yes --> SKIP{"skipped name?"}
    SKIP -- ".build, DerivedData, .xmr-*" --> DROP
    SKIP -- no --> XCODEPROJ{".xcodeproj?"}
    XCODEPROJ -- yes --> PROJ["xcuserdata: empty directory<br>xcshareddata: copy<br>everything else: symlink"]
    XCODEPROJ -- no --> RECURSE["mkdir and recurse"]
    KIND -- no --> REPLACED{"Replacements.content: by relative path,<br>or by resolved path for a symlink"}
    REPLACED -- found --> WRITE["write its content, wrapped by LintSuppression<br>left alone when kept unchanged in a warm slot"]
    REPLACED -- "none, or nothing replaced" --> KINDOFFILE{"a .swift file, or itself a symlink?"}
    KINDOFFILE -- yes --> SYMLINK["symlink to original"]
    KINDOFFILE -- no --> COPY["copy, modification date kept"]
```

**Wrapping the replaced files.** Every replaced file is written through `LintSuppression.wrapping`, so a SwiftLint build tool plugin skips it; see [LintSuppression](#sandboxlintsuppressionswift).

**Matching the replaced files.** The schematized or mutated paths are resolved once, and each is keyed by its path relative to the resolved project root; the walk builds each item's relative path as it descends and looks it up, so no file is resolved for that. Only a file that is itself a symlink is resolved, and matched by where it points. When nothing is replaced — `createClean`, or a run with no schematized file — the lookup is skipped altogether.

**Links and copies.** An unchanged `.swift` file is a symlink to the original, and so is any file that is already a symlink in the project, whatever it points at. Every other unchanged file — resources, manifests, scheme files, a workspace's `xcshareddata`, the contents of an Icon Composer `.icon` bundle — is a copy, with its modification date kept (`FileManager.copyItem` preserves it), so an incremental build sees it unchanged. Links were once the rule for every file, and two compilers rejected them: `actool` refuses a symlinked `icon.json` ("The “icon.json” entry must be a regular file.") and does not find a symlinked layer image; and Xcode preserves the links inside a folder reference when it copies it into the bundle, so an embedded framework's resource folder reached the app as symlinks pointing outside it, and the simulator refused to install the unmutated test host (`MIInstallerErrorDomain` code 70, `InvalidSymlink`). The copy rule covers both without a special case.

**Off the cooperative pool.** All three are `async` but the work is synchronous file system calls, which used to occupy a cooperative thread for the whole walk — threads that simulator and process work wait on. `offCooperativePool` runs it on a global dispatch queue and resumes the caller through a continuation.

**Kept sandboxes.** With `warm` set — `RunCommand` sets it unless `--no-warm-sandbox`; a reproduction and the tests use the default `nil` — `populate` claims a slot of the project (`WarmSandboxes.claim`) instead of making a fresh directory, and the sandbox carries the slot (`Sandbox.slot`). Before the walk, `Replacements.unchanged(in:)` lists the replaced files that already sit in the slot as regular files with exactly the content about to be written, and `WarmSandboxes.prune` removes everything else except `.build`, `.xmr-derived-data` and the lock; the walk then recreates every link and directory as for a fresh sandbox and skips the files in `kept`. A kept file keeps its modification date, so a schema that did not change since the last run does not recompile; everything else is rebuilt incrementally on top of the build that is there. Removing and recreating a symlink does not touch the file it points to, and Swift Build signs inputs through the link, so a refreshed sandbox whose sources did not change builds as a no-op (measured on swift-cpd: 2.2 s against 16.6 s cold). A slot whose prune or walk throws is unlocked before the error leaves.

**Post-processing (`create(projectPath:schematizedFiles:)`, and `createClean` with `disablingSwiftLint: true`):**

The copy pass collects the sandbox paths of `.xcodeproj` directories as it encounters them. It excludes projects under `Pods`, `.derived-data` and `.xcworkspace` directories and never descends through symlinks or into another project to find them. A package with no Xcode projects needs no further traversal.

In path order, `disableSwiftLintBuildPhases` patches each collected project's `project.pbxproj`. It replaces the `shellScript` of every `PBXShellScriptBuildPhase` that contains `swiftlint` (any case) with `exit 0\n`. It removes the sandbox symlink and writes the patched XML in its place, leaving the original intact.


---

## Sandbox/Sandbox.swift

```swift
struct Sandbox: Sendable {
    let rootURL: URL
    var slot: WarmSandboxes.Slot?
    var isPersistent: Bool { get }
    func cleanup() throws
}
```

A lightweight wrapper around the sandbox root URL.

| Field | Description |
|---|---|
| `rootURL` | Absolute URL of the `xmr-<pid>-<UUID>` or `warm-<key>-<n>` directory in `$TMPDIR` |
| `slot` | The claimed slot of a kept sandbox, with its lock; `nil` for a throwaway one |

`cleanup()` removes the entire `rootURL` directory tree via `FileManager.default.removeItem(at:)` for a throwaway sandbox, and only releases the lock (`Slot.unlock`) for a kept one, whose directory and build stay for the next run. The executors release a sandbox through `release(keepingFor:)` (`Plan/Reproduction.swift`): it is kept, and its path recorded, when a `Reproduction` is passed, and `cleanup()` runs otherwise.

---

## Sandbox/LintSuppression.swift

```swift
enum LintSuppression {
    static let opening: String
    static let closing: String
    static func wrapping(_ content: String) -> String
    static func unwrapping(_ content: String) -> String
}
```

Hides the code the tool writes into the sandbox from SwiftLint. `wrapping` puts `opening` (`// swiftlint:disable all` and a newline) before the content and `closing` (a newline and `// swiftlint:enable all`) after it; `unwrapping` takes them off again, and leaves content that does not carry both as it is. The round trip is exact, with or without a trailing newline, because `closing` always adds its own.

Patching the pbxproj (`disableSwiftLintBuildPhases`) switches off SwiftLint run-script phases, but a SwiftLint *build tool plugin* is not a build phase: once `-skipPackagePluginValidation` lets it run, it lints the sandbox and fails the build on `__SwiftMutationTesting_<hash>` (`type_name`) and `__swiftMutationTestingID_<hash>` (`identifier_name`), so every mutant of a target using the plugin was reported `unviable`. The pair is used rather than a lone `disable all` because `blanket_disable_command` reports a disable that is never re-enabled; with both, the file lints clean even under `--strict` with `superfluous_disable_command`. A block comment (`/* swiftlint:disable all */`) on the first line would keep line numbers, but SwiftLint does not honour it.

Written by `SandboxFactory` (every replaced file), `SchemaNarrower.excludeProblematicMutants` (the narrowed schema) and `IncompatibleMutantExecutor` (each mutated file, SPM and Xcode). `ApplicationVerifier` compares a copy with its original through `unwrapping`, so a wrapped copy of an unchanged file is still caught. Every line of a wrapped file is one below the original's; `SchemaNarrower` maps compiler errors against the sandbox copy itself, so it is unaffected.

---

## Sandbox/SandboxLink.swift

```swift
enum SandboxLink {
    static func restore(at sandboxPath: String, to originalPath: String) throws
}
```

Puts a sandbox file back as a symlink to the project's original, removing whatever is at the path first — a mutated copy, a schema, or nothing. Throws `IntegrityError.sourceNotRestored` when the link cannot be created, since a sandbox missing that file would fail every later build and have its mutants cached as unviable. `IncompatibleMutantExecutor` restores with it after each mutant in a warm sandbox, SPM and Xcode — when the mutant's run throws, the restore is attempted with `try?` and the original error rethrown — `SchemaInstaller` for every file a batch leaves out, which is how `SchemaSandbox.restore` puts the whole sandbox back, and `SchemaNarrower` when it gives up on a file's schema.

---

## Sandbox/SandboxName.swift

```swift
enum SandboxName {
    static let prefix: String
    static var directory: URL { get }
    static func make(pid: pid_t = getpid()) -> String
    static func ownerPID(of name: String) -> pid_t?
    static func isOwnerAlive(of name: String) -> Bool
}
```

The one place that knows how a sandbox directory is named and where it lives, so that the side that creates them and the side that deletes them cannot drift apart. `directory` is `$TMPDIR/swift-mutation-testing/` — `temporaryRoot(environment:)` reads `TMPDIR` from the environment and falls back to `FileManager.default.temporaryDirectory` when it is absent or empty, since on macOS Foundation's temporary directory comes from `confstr(_CS_DARWIN_USER_TEMP_DIR)` and ignores the variable; `make()` produces `xmr-<pid>-<UUID>`; `ownerPID(of:)` reads the pid back, or `nil` when the name was not made by this scheme; `isOwnerAlive(of:)` answers whether that process still exists. See **Ownership** under `SandboxCleaner` below for what the sweep does with the answer.

---

## Sandbox/WarmSandboxes.swift

```swift
struct WarmSandboxes: Sendable {
    static let prefix: String
    static let lockName: String
    static let projectName: String
    static let keptDirectories: Set<String>
    static let keptFiles: Set<String>
    var directory: URL = SandboxName.directory

    struct Slot: Sendable {
        let index: Int
        let lockDescriptor: Int32
        func unlock()
    }

    struct LockError: Error, LocalizedError { let path: String }

    static func key(for projectPath: String) -> String
    static func canonicalPath(of projectPath: String) -> String
    static func name(for projectPath: String, slot: Int) -> String
    func claim(projectPath: String, from index: Int = 0) throws -> (URL, Slot)
    func slots(of projectPath: String) -> [URL]
    func removeAll(projectPath: String)
    func removeAbandoned()
    func prune(_ sandboxURL: URL, keeping kept: Set<String>) throws
}
```

The sandboxes a project keeps between runs, so that the schema build and the warm builds of the incompatible path are incremental instead of cold. SwiftPM's and Xcode's incremental builds are keyed by absolute path, so a built `.build` cannot be cloned to another directory and used from there: the sandbox has to be the same directory every run.

| Method | Description |
|---|---|
| `key(for:)` | The first 16 hex digits of the SHA-256 of the project's canonical path (`canonicalPath(of:)`, symlinks resolved): one family of slots per project, whatever path spelling or symlink the run was started with |
| `name(for:slot:)` | `warm-<key>-<slot>` |
| `claim(projectPath:from:)` | Walks the slots from `index` up (0 by default), creates each directory if needed, and takes the first whose lock it can get, calling itself with the next index when a lock is held: the `lock` file inside the slot is opened `O_WRONLY \| O_CREAT \| O_CLOEXEC` and `flock`ed exclusively without waiting (`LOCK_EX \| LOCK_NB`); a held lock means a live run of the same project owns that slot, and the next one is tried. The owner's pid replaces the file's content, for anyone looking. The lock lives with the open descriptor — closed on `unlock`, or by the kernel when the process ends, however it ends — so a crashed or killed run leaves nothing stale and no staleness check is needed; `O_CLOEXEC` keeps the test and build processes from inheriting it. A lock file that cannot be opened, a directory in its place say, throws `LockError` naming its path. Once the slot is taken, its `project` file (`projectName`) is written with the project's canonical path, for `removeAbandoned` |
| `slots(of:)` | The project's slot directories, in order |
| `removeAll(projectPath:)` | Removes every slot of the project whose lock can be taken — what `--no-warm-sandbox` does before its run; a slot a live run holds stays |
| `removeAbandoned()` | Removes every `warm-` slot of the directory whose lock can be taken and whose project is gone: when the slot has a `project` file, the path in it no longer exists; when it has none (a slot from before 1.9.0), no symlink in the slot outside `.build` and `.xmr-derived-data` resolves any more, walking into the slot's directories since an Xcode project's Swift files link from below its top level. A slot a live run holds, one whose project still exists, and an entry that is not a directory (its lock cannot be opened) stay. Run by `SandboxCleaner.removeOrphaned` on every `run` and `reproduce` (#334) |
| `prune(_:keeping:)` | Empties a slot for a refresh, keeping `.build` and `.xmr-derived-data` (`keptDirectories`), the lock and the project file (`keptFiles`), and the files in `kept` with the directories that lead to them; see **Kept sandboxes** under `SandboxFactory` |

Every claim walks from slot 0, so the schema sandbox takes the first free slot — slot 0 unless another run of the project holds it — and the warm sandboxes `IncompatibleMutantExecutor` creates with `createClean` the free slots after it, in the order they are claimed; the schema sandbox is also the first warm sandbox, as before, so after the first run no build of a run is cold. Two runs of the same project at once take disjoint slots. The sweep of `SandboxCleaner.removeOrphaned` leaves the kept slots of a project that still exists alone and removes those of projects that are gone (`removeAbandoned`); `--no-warm-sandbox` removes a project's at once, and macOS removes entries of `$TMPDIR` unused for three days. Before 1.9.0 nothing removed a slot once its project was deleted or moved, and a machine that ran the test suite gathered tens of thousands of them (#334); the tests now point `WarmSandboxes` at a temporary directory or remove their slots with the project copy, so `swift test` leaves nothing under `$TMPDIR/swift-mutation-testing`. Each slot holds a full build — about 520 MB for swift-cpd with its tests.

Not used by a reproduction (`Reproducer` builds its executor with the default factory), which keeps the cold sandbox it prints the path of.

---

## Sandbox/SandboxCleaner.swift

```swift
enum SandboxCleaner {
    static func removeOrphaned(in directory: URL = SandboxName.directory)
    static func register(_ sandbox: Sandbox, in registry: SandboxRegistry = .shared)
    static func deregister(in registry: SandboxRegistry = .shared)
    static func terminate(
        registry: SandboxRegistry = .shared,
        processGroups: ProcessGroupRegistry = .shared,
        exit: (Int32) -> Void = SignalTarget.process.exit
    )
    static let handledSignals: [Int32]
    static func installSignalHandlers()

    struct SignalTarget: Sendable {
        static let process: SignalTarget
        static func ignoringResult<Result>(
            of function: @escaping @Sendable (Int32) -> Result
        ) -> @Sendable (Int32) -> Void
        let registry: SandboxRegistry
        let processGroups: ProcessGroupRegistry
        let exit: @Sendable (Int32) -> Void
    }
}
```

Handles cleanup of orphaned and active sandbox directories.

| Method | Description |
|---|---|
| `removeOrphaned(in:)` | Scans the directory for `xmr-*` entries and removes the ones whose owning process is gone; the kept `warm-*` slots are not looked at. Called through `SandboxCleaner.clearLeftovers()` (CLI/CommandSupport.swift) by `RunCommand` before `MutantExecutor` runs and by `ReproduceCommand`, to clean up sandboxes from interrupted runs |
| `register(_:in:)` | Records the sandbox as the active one in the registry |
| `deregister(in:)` | Forgets the active sandbox without touching the directory |
| `terminate(registry:processGroups:exit:)` | What a signal does: kills every test process group still in flight, removes the active sandbox, then calls `exit(1)` |
| `installSignalHandlers()` | Installs an empty C handler for each of `handledSignals` (`SIGINT`, `SIGTERM`, `SIGHUP`), and once per process a dispatch signal source for each, on a global `.userInitiated` queue, that calls `terminate` with the current `SignalTarget` |
| `SignalTarget.ignoringResult(of:)` | Wraps a function of any result type as the `(Int32) -> Void` exit: `process` passes `_exit`, whose `(Int32) -> Never` Swift does not convert to `Void` |

**The cleanup does not run in the signal handler.** It used to: the C handler took a lock, built a `String` and a `URL`, called `FileManager.removeItem` and freed memory, none of which is async-signal-safe — a signal landing while another thread held the malloc lock could deadlock the tool on its way out. The C handler is now empty, which is safe by definition, and the work runs on a `DispatchSourceSignal`, whose event handler is an ordinary block on a dispatch queue: kqueue records the signal whatever its disposition. The handler is a function rather than `SIG_IGN` because an ignored signal stays ignored across `exec`, and every test process would then ignore the `SIGTERM` a timeout sends; a caught signal is reset to its default in the child.

The sources cannot capture anything that changes per run, so what they clean and how they exit come from the module-level `signalTarget`, a `Mutex<SignalTarget>`. In a run it always holds `SignalTarget.process` — the shared registry and `_exit` — and nothing but the sources ever take the lock. The tests' `SandboxCleaner.withSignalTarget(_:_:)`, in the test target's support files, points it at another registry and exit for the length of a body and then restores it, so a test can send a real signal to the sources that were really installed without removing another test's sandbox or ending the test process; it replaces the mutable exit-handler global the handler used to read, which tests swapped without any synchronisation.

**Test processes die with the run.** Every test process leads a process group of its own (Foundation's `Process` starts it so, and `ProcessRunner` checks it), which is what lets a timeout kill a whole test tree at once, but it also takes the process out of the terminal's foreground group: Ctrl-C reaches the tool and nothing else. The handler used to remove the sandbox and `_exit`, so a mutant stuck in a loop kept running with no parent and no deadline, from a bundle that no longer existed — one ran at ~900% CPU for ten hours before anyone looked (#105). `terminate` now kills the groups registered in `ProcessGroupRegistry` first, before the sandbox they run from is deleted. `SIGHUP` joins the handled signals because closing the terminal or the IDE that started the run sends it, and its default action ends the tool just as silently. `SIGKILL` and a crash cannot be handled; the next run's `OrphanedProcessReaper` cleans up after those.

**Ownership.** The sweep used to run at startup, before arguments were parsed, and it deleted every `xmr-*` directory in `$TMPDIR` on the grounds that a sandbox found at startup must belong to a run that is over. It does not: a second invocation — `--help` included — destroyed the sandbox of a run already in progress, and that run then reported every remaining mutant as unviable, or died without writing a report (#86, reported by @jwp23 with the mechanism pinned to the line).

The name now carries the owner: `SandboxName.make()` puts the creating process's pid in the directory name, and the sweep keeps any directory whose pid is still alive (`kill(pid, 0)`, treating `EPERM` as alive — the process exists, it is simply not ours to signal). Putting the pid in the name rather than in a file inside the directory is what makes this safe without a lock: the directory is named by `createDirectory` itself, so there is no window in which a live sandbox looks unowned.

A name that does not parse — anything from a version before this, or a foreign directory that happens to start with `xmr-` — is treated as orphaned, which preserves the old behaviour for leftovers. Parsing is strict about both halves: the pid must be positive, and the remainder must be a well-formed UUID, so an old `xmr-<UUID>` whose UUID opens with digits is not read as a pid and left behind forever.

The one case this does not cover is a crashed run whose pid has since been reused by an unrelated process: its sandbox is kept rather than swept. That leaks a temp directory until the system purges `$TMPDIR`; it does not lose anyone's data, which is the trade the old behaviour got backwards.

**Where the sweep looks, and when.** Up to 1.5.0 sandboxes were created loose in `$TMPDIR` and the sweep ran in `main()`, before arguments were parsed. Listing a directory costs time in proportion to everything in it, not just our entries, and `$TMPDIR` is shared with every other tool on the machine: with a few hundred thousand leftovers from other test suites, `--version` took twenty seconds, all of it inside `contentsOfDirectory`. Sandboxes now live in a directory of their own, so the sweep lists only what this tool created, and it runs from `clearLeftovers()`, which `RunCommand` and `ReproduceCommand` call right before mutants are executed, so commands that never execute any never pay for it. Sandboxes an older version left loose in `$TMPDIR` are not swept; macOS purges them from `$TMPDIR` on its own.

---

## Sandbox/OrphanedProcessReaper.swift

```swift
struct OrphanedProcessReaper: Sendable {
    var processes: @Sendable () -> [pid_t]
    var arguments: @Sendable (pid_t) -> [String]?
    var descendants: @Sendable (pid_t) -> [pid_t]
    var isOwnerAlive: @Sendable (String) -> Bool
    var kill: SystemCalls.Kill

    @discardableResult func reap() -> [pid_t]
    static func sandboxName(in arguments: [String]) -> String?
}
```

Kills test processes left running by a run that is gone. `SandboxCleaner.clearLeftovers()` calls `reap()` right before `SandboxCleaner.removeOrphaned()`.

A run that is killed with `SIGKILL` or crashes never reaches the signal handler, so a mutant stuck in a loop at that moment keeps running forever, reparented to `launchd` (#105). The directory sweep does not help: it removes the sandbox and leaves the process, which keeps running from its unlinked bundle. The reaper therefore looks at processes rather than directories. It reads each process's `argv` (`ProcessTree.arguments(of:)`, from `sysctl` on macOS and `/proc` on Linux), looks for a path component that `SandboxName.ownerPID(of:)` accepts — `swiftpm-testing-helper` always carries one in `--test-bundle-path` — and kills the process and its descendants when that owner is no longer alive.

Two rules keep it from killing anything that is not ours:

- **Only strict sandbox names are matched.** `xmr-<pid>-<UUID>` must parse, and the owner must be dead by the same test the directory sweep uses. A legacy `xmr-<UUID>` name has no owner to check, so it is left alone.
- **Only the current user's processes are visible.** `KERN_PROCARGS2` refuses to read another user's arguments. The current process, and anything in a sandbox it owns, is skipped.

Every dependency is injectable, so the tests exercise each rule with a recording `kill` and one real orphan, a `tail -f` inside a dead run's sandbox.

---

## Sandbox/SandboxRegistry.swift

```swift
final class SandboxRegistry: Sendable {
    static let shared: SandboxRegistry
    func register(_ sandbox: Sandbox)
    func deregister()
    func cleanup()
}
```

Holds the path of the sandbox a signal should remove. The path is a C string, because a C signal handler cannot capture Swift context, and the pointer to it lives in an `Atomic<Int>`: every operation takes the pointer out with a single `exchange`, so exactly one caller ever owns — and frees — a given pointer, and a signal arriving mid-`deregister` finds either the path or nothing, never a half-freed one.

Before this it was a `nonisolated(unsafe)` global read and cleared in two steps. A run only ever touches it from one task, but the test suite runs `MutantExecutor` from several tests at once, and two of them clearing it together freed the same pointer twice: the test process died with `SIGABRT` often enough to fail CI on unrelated changes. `SandboxCleaner`'s methods take the registry as a parameter defaulting to `shared`, so the tests of the mechanism use a registry of their own and the executor tests cannot disturb them.

---

## Build/BuildStage.swift

```swift
struct BuildStage: Sendable {
    let launcher: any ProcessLaunching

    func build(
        sandbox: Sandbox,
        arguments: [String],
        scheme: String,
        destination: String,
        timeout: Double
    ) async throws -> BuildArtifact

    func buildSPM(
        sandbox: Sandbox,
        timeout: Double
    ) async throws -> BuildArtifact

    func run(_ request: ProcessRequest, in sandbox: Sandbox) async throws -> (exitCode: Int32, output: String)
    static func isStale(exitCode: Int32, output: String, in sandbox: Sandbox) -> Bool
    static func perMutantXctestrunURL(in directory: URL) -> URL
    static func isPerMutantXctestrun(_ url: URL) -> Bool
}
```

Runs a single build inside the sandbox.

**A kept sandbox builds cold once when its build is stale.** Every build of a sandbox — the two above, and the warm-up and per-mutant builds of `IncompatibleMutantExecutor`, SPM and Xcode — goes through `run`, which launches the request and, for a kept sandbox (`Sandbox.isPersistent`) whose build failed for a reason that is not a compile error in its files, removes `.build` and `.xmr-derived-data` (`WarmSandboxes.keptDirectories`) and launches it once more. `isStale` is the rule: a non-zero exit that is not the timeout's, with no `error:` located under the sandbox root (`SchemaNarrower.errorLocations`). A mutant that does not compile is always reported at a file of the sandbox, so its build is never retried and its verdict is unchanged; a module built by another toolchain, a missing object or a link error after a crash mid-build are not, and cost one cold build rather than a run that reports every mutant unviable. A throwaway sandbox is never retried.

**Xcode path (`build`):**

```mermaid
flowchart TD
    A["BuildStage.run: xcodebuild build-for-testing<br>-scheme -destination<br>-derivedDataPath sandbox/.xmr-derived-data<br>-skipPackagePluginValidation -skipMacroValidation<br>COMPILER_INDEX_STORE_ENABLE=NO<br>+ container and --xcodebuild-arg arguments"] --> S{"kept sandbox, and isStale?"}
    S -- yes --> R["remove .build and .xmr-derived-data<br>launch once more"]
    S -- no --> B{"exit code?"}
    R --> B
    B -- "SPMResultParser.timedOutExitCode" --> TO["throw BuildError.timedOut"]
    B -- "other non-zero" --> FAIL["throw BuildError.compilationFailed"]
    B -- 0 --> C["every .xctestrun in Build/Products, by name,<br>each read into an XCTestRunPlist;<br>a UUID-named one is the tool's own: removed, not read"]
    C -- "none parses" --> NFE["throw BuildError.xctestrunNotFound"]
    C -- "the -testPlan plan's, else the only one,<br>else the one default test plan's" --> F["BuildArtifact"]
    C -- "several, none the default" --> SEV["throw BuildError.severalXctestruns(names:)"]
```

Passes the resolved container as `-workspace <path>` or `-project <path>`, relative to the sandbox root; with none, `xcodebuild` is given no container. It no longer scans the sandbox for one: the first `.xcworkspace` of a directory listing is not a decision.

Nor is the first `.xctestrun`. A scheme with test plans gets one `.xctestrun` per plan from `build-for-testing` (`<Scheme>_<Plan>_<platform>.xctestrun`, with a `TestPlan` block naming the plan and whether it is the scheme's default), and a kept sandbox may hold files of earlier builds, and the per-mutant `.xctestrun` of a run that was killed while a mutant was under test (`TestExecutionStage` writes one next to the build's own, named by `perMutantXctestrunURL(in:)` with a UUID, and deletes it in a `defer` that a `SIGKILL` or the Stop button of an Xcode Run Script phase never reaches). `xctestrun(in:testPlan:)` first removes every file `isPerMutantXctestrun` recognises — a UUID name with the `.xctestrun` extension, which `build-for-testing` never produces — so a leftover is never mistaken for a build output (#319), then reads every other one, sorted by name, and takes the one whose plan `-testPlan` names among the arguments (`ToolRequests.testPlan(in:)`), else the only one, else the one marked default; several with no single default end the run with `BuildError.severalXctestruns(names:)`, whose message lists them and says to pass `-testPlan`.

**SPM path (`buildSPM`):** Runs `swift build --build-tests` (with `--disable-index-store` on macOS) in the sandbox directory, through `run` like the Xcode build. Returns a `BuildArtifact` whose `derivedDataPath` is `<sandbox>/.build`, with no `.xctestrun` and no plist.

On both paths the timeout exit code (`SPMResultParser.timedOutExitCode`) becomes `BuildError.timedOut(seconds:output:)` and any other non-zero exit `BuildError.compilationFailed(output:)`, each carrying the build output.

Both requests come from `ToolRequests` (`buildForTesting(in:scheme:destination:arguments:timeout:)`, given `BuildOptions.xcodeArguments` — the container's arguments followed by the user's `--xcodebuild-arg` ones — and `swiftBuildTests(in:timeout:)`). Derived data is placed at `ToolRequests.derivedDataPath(in:)` — `<sandbox>/.xmr-derived-data` — to keep it inside the sandbox directory.

---

## Build/ToolRequests.swift

```swift
enum ToolRequests {
    static let noTestDiagnostics: [String]   // ["-collect-test-diagnostics", "never"]
    static let skipPackageValidation: [String]   // ["-skipPackagePluginValidation", "-skipMacroValidation"]
    static let noIndexStore: [String]   // ["COMPILER_INDEX_STORE_ENABLE=NO"]
    static func swiftBuildTests(in sandbox: Sandbox, timeout: Double) -> ProcessRequest
    static func swiftTest(
        in sandbox: Sandbox, filter: String?, environment: [String: String], timeout: Double
    ) -> ProcessRequest
    static func buildForTesting(
        in sandbox: Sandbox, scheme: String, destination: String, arguments extraArguments: [String], timeout: Double
    ) -> ProcessRequest
    static func xcodebuild(
        _ arguments: [String], in sandbox: Sandbox, environment: [String: String] = [:], timeout: Double
    ) -> ProcessRequest
    static func derivedDataPath(in sandbox: Sandbox) -> String
    static func testPlan(in arguments: [String]) -> String?
    static func withoutTestPlan(_ arguments: [String]) -> [String]
}
```

Every `swift` and `xcodebuild` invocation a run builds and tests a sandbox with, assembled in one place so every path does it the same way. Each request runs in the sandbox root, inherits the tool's environment and adds `environment` on top (`additionalEnvironment`).

| Method | Invocation | Used by |
|---|---|---|
| `swiftBuildTests` | `swift build --build-tests`, plus `--disable-index-store` on macOS (`noSPMIndexStore`) | `BuildStage.buildSPM`, `IncompatibleMutantExecutor` (warm and per-mutant SPM builds) |
| `swiftTest` | `swift test --skip-build [--filter <filter>]` | `TestExecutionStage` (SPM without bundles), `IncompatibleMutantExecutor` (SPM tests), `BaselineProbe` |
| `buildForTesting` | `xcodebuild build-for-testing -scheme -destination -derivedDataPath -skipPackagePluginValidation -skipMacroValidation COMPILER_INDEX_STORE_ENABLE=NO`, then the given arguments — `BuildOptions.xcodeArguments`, the container's and the user's `--xcodebuild-arg` ones, so a user's repeated setting wins (`xcodebuild` takes the last) | `BuildStage.build` (the schematized build, `FallbackExecutor`'s, `UnmutatedBuildCheck`'s and `UnmutatedSuiteCheck`'s), `IncompatibleMutantExecutor` (the Xcode workers' warm builds, each mutant's incremental build, and a reproduction's cold ones) |
| `xcodebuild` | `xcodebuild` with the given arguments | `TestExecutionStage` (`test-without-building`), `IncompatibleMutantExecutor.testXcode` |
| `derivedDataPath` | `<sandbox>/.xmr-derived-data` | every Xcode build and test |
| `testPlan(in:)` | the value after `-testPlan` in the given arguments, if any | `BuildStage.build`, to choose that plan's `.xctestrun` |
| `withoutTestPlan` | the given arguments minus `-testPlan` and its value | `TestExecutionStage` (`test-without-building -xctestrun`, which `xcodebuild` refuses with `-testPlan`; the builds and `IncompatibleMutantExecutor.testXcode` keep it, since they pass `-scheme`) |
| `skipPackageValidation` | `-skipPackagePluginValidation -skipMacroValidation` | appended to every `build-for-testing`: a package's build tool plugins (SwiftLint's, `swift-openapi-generator`'s) and macros need a trust prompt that a headless build cannot answer, so without them every build of such a project fails at `Validate plug-in` |
| `noIndexStore` | `COMPILER_INDEX_STORE_ENABLE=NO` | appended to every `build-for-testing` after `skipPackageValidation` and before the given arguments, so a user's own `COMPILER_INDEX_STORE_ENABLE` wins; `swiftBuildTests` passes `--disable-index-store` on macOS for the same reason: nothing reads a sandbox's index store, and skipping it took 1.1 s off a 15 s cold build of swift-cpd. On Linux the flag is left out (`noSPMIndexStore` is empty there), because SwiftPM's test discovery reads the index store and fails without it |
| `noTestDiagnostics` | `-collect-test-diagnostics never` | appended to every `test-without-building`, in `TestExecutionStage` and `IncompatibleMutantExecutor.testXcode`; see [Execution](07-execution.md#executionincompatiblemutantexecutorxcodeswift) for why |

Before, each caller built its own `ProcessRequest`, and the incompatible Xcode path put its derived data in `.derived-data` while the schematized build used `.xmr-derived-data`; there is now one directory.

---

## Build/BuildArtifact.swift

```swift
struct BuildArtifact: Sendable {
    let derivedDataPath: String
    let xctestrunURL: URL?
    let plist: XCTestRunPlist?
}
```

| Field | Description |
|---|---|
| `derivedDataPath` | Xcode: the path passed to `-derivedDataPath`, reused by `test-without-building`. SPM: `<sandbox>/.build` |
| `xctestrunURL` | URL of the chosen `.xctestrun` file in `Build/Products`; `nil` for SPM |
| `plist` | Parsed representation of the `.xctestrun` plist; `nil` for SPM, which is how `TestExecutionStage` tells the two paths apart |

---

## Build/BuildError.swift

```swift
enum BuildError: Error, Equatable, LocalizedError {
    case compilationFailed(output: String)
    case timedOut(seconds: Double, output: String)
    case xctestrunNotFound
    case severalXctestruns(names: [String])

    var errorDescription: String? { get }
}
```

Conforms to `LocalizedError` to provide structured error descriptions that propagate through generic `catch` blocks; the build output, when there is any, comes before the message. `==` compares the cases only, not their payloads, except `severalXctestruns`, whose names must match.

| Case | Condition | Handling |
|---|---|---|
| `compilationFailed(output:)` | Build exits with non-zero code | Caught by `MutantExecutor`: on SPM it starts `SchemaNarrower`; on Xcode — or when narrowing blames no mutant — `UnmutatedBuildCheck` builds the unmutated project, which turns a second failure into `BaselineError.buildFailed`, and otherwise `FallbackExecutor` takes over. In `FallbackExecutor` it marks the file's mutants `.unviable` |
| `timedOut(seconds:output:)` | Build did not finish within `--build-timeout` | Ends the run when any build times out, rather than reporting the mutants unviable or timed out — a build that ran out of time says nothing about them. This holds for the schematized build, the per-file builds of `FallbackExecutor` and the warm and per-mutant builds of `IncompatibleMutantExecutor` |
| `xctestrunNotFound` | No `.xctestrun` in `Build/Products`, or plist parse failure | Propagates; fatal |
| `severalXctestruns(names:)` | Several `.xctestrun` files in `Build/Products` and none, or more than one, marked the default test plan | Propagates; fatal. The message lists the files and says to pass `--xcodebuild-arg -testPlan --xcodebuild-arg <name>` |

---

← [Schematization](05-schematization.md) | Next: [Execution →](07-execution.md)
