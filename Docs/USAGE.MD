# Usage & Configuration Guide

This guide covers every way to run and configure `swift-mutation-testing`, from a first run to full CI integration.

---

## Table of Contents

1. [Quick Start](#quick-start)
2. [Running inside Xcode](#running-inside-xcode) — an aggregate target whose build lists the survivors in the issue navigator
3. [Configuration File](#configuration-file)
4. [CLI Reference](#cli-reference)
5. [Plans](#plans) — shard a run across machines, merge, resume, reproduce one mutant
6. [Parallelism](#parallelism)
7. [Which tests a mutant runs](#which-tests-a-mutant-runs)
8. [Kept sandboxes](#kept-sandboxes)
9. [Output Formats](#output-formats)
10. [Suppressing Mutations](#suppressing-mutations)
11. [Quality Gate](#quality-gate)
12. [CI/CD Integration](#cicd-integration)
13. [Exit Codes](#exit-codes)

---

## Quick Start

### Generate a configuration file

```bash
# Auto-detects project type, scheme, destination, test targets, and testing framework
swift-mutation-testing init
```

This writes `.swift-mutation-testing.yml` at the project root. Review and adjust the generated file before running. For SPM packages, `scheme` and `destination` are not required and will be omitted. `init` never overwrites: when the file already exists it stops with exit code `1`.

### Run mutation testing

```bash
swift-mutation-testing
```

### Run an SPM package

```bash
# SPM packages are auto-detected — no scheme or destination needed
swift-mutation-testing /path/to/my-package
```

### Run on Linux

A SwiftPM package runs on Linux the same way, with the same command, from a static binary or a build from source ([Installation Guide](INSTALLATION.MD#download-a-pre-built-binary)); a Swift 6.2 or later toolchain must be on `PATH`, since the run calls `swift build`.

```bash
swift-mutation-testing /path/to/my-package
```

What runs there: the tests are built with `swift build --build-tests`, the one test product SwiftPM builds on Linux runs each mutant's tests directly, and the per-mutant coverage map is collected as on macOS, so a mutant runs only the tests that reach it and one no test reaches is reported without running anything. Under `--no-cache` there is no map and every mutant runs the whole suite, so give `--timeout` room for it under `--concurrency`, or mutants the tests never reach are reported as timeouts. The sandboxes are kept under `$TMPDIR/swift-mutation-testing`, which is `/tmp/swift-mutation-testing` on a Linux where `TMPDIR` is unset ([Kept sandboxes](#kept-sandboxes)). A timeout kills the whole process tree of the mutant's run through `/proc`.

What does not: Xcode projects and workspaces, simulators and schemes. The run stops before building, with exit code `1`, when the directory holds an `.xcodeproj` or `.xcworkspace` and no `Package.swift`, or when any of `--scheme`, `--destination`, `--workspace` or `--project` (or its field in the configuration file) is given:

```text
Xcode projects are only supported on macOS
```

and `--xcodebuild-arg` stops with the message it gives for a package on any platform:

```text
--xcodebuild-arg applies to Xcode projects only
```

### Run on macOS without a simulator

```bash
swift-mutation-testing \
  --scheme MyScheme \
  --destination "platform=macOS"
```

### Run an Xcode workspace

A workspace — several projects, CocoaPods, or local packages next to the app — is built as such, with `-workspace`. Without a flag the tool looks at the project root: one `.xcworkspace` is the container, otherwise one `.xcodeproj`. Two candidates of the same kind stop the run before anything is built, naming them, rather than letting the directory order choose:

```
found App.xcworkspace and Tools.xcworkspace at the project root; pass --workspace (or the `workspace` key) to choose one
```

Name the container with `--workspace` or `--project` (or the `workspace` / `project` keys), relative to the project root; it may sit in a subdirectory. A root with no container of its own is never built blind either: when workspaces or projects sit below it, the run stops and lists them (`no .xcworkspace or .xcodeproj at the project root, but found Apps/App.xcworkspace … below it; pass --workspace or --project …`). `init` writes the one it finds, so the generated file runs as is; when it cannot choose, it writes the reason and every candidate, commented out, for you to pick.

```bash
swift-mutation-testing --workspace Apps/App.xcworkspace --scheme App --destination "platform=macOS"
```

Every project of the workspace is schematized in the one build, whichever project or module a mutant is in, and every SwiftLint build phase in every project of the sandbox is switched off, so a linter does not fail the build on generated code. Every `build-for-testing` also passes `-skipPackagePluginValidation` and `-skipMacroValidation`: the build tool plugins (SwiftLint's, `swift-openapi-generator`'s) and macros of the project's packages run without the trust prompt that a headless build cannot answer. A SwiftLint build tool plugin runs on the sandbox too, so every source the tool writes there — schematized, narrowed or mutated — is wrapped in `// swiftlint:disable all` and `// swiftlint:enable all`: the generated identifiers (`__SwiftMutationTesting_<hash>`) do not fail the build on `type_name` or `identifier_name`. In a kept build log, an error in such a file is one line below where the original has it. Two limits:

- **Projects outside the root.** A workspace that references a project outside the project root (`../Shared/Shared.xcodeproj`) is refused with the list of such projects: the sandbox holds only the root. Run from a directory that contains every project of the workspace.
- **CocoaPods.** `Pods/` reaches the sandbox by symlink and is never mutated only if it is out of scope: keep it outside `--sources-path`, or add `--exclude /Pods/`.

### Extra xcodebuild arguments

A project that needs more than the tool passes — signing updates, an `.xcconfig`, a build setting — gets it with `--xcodebuild-arg`, once per argument, or with the `xcodebuild-args` list in the configuration file. The command line replaces the file's list as a whole. Each argument is appended, in order, to every `xcodebuild` call of the run: the shared `build-for-testing`, the per-file and per-mutant builds, and every `test-without-building`. They come after the settings the tool passes itself, such as `COMPILER_INDEX_STORE_ENABLE=NO` on every build, and `xcodebuild` takes the last value of a repeated setting, so an argument of yours wins.

```bash
swift-mutation-testing --scheme App --destination "platform=macOS" \
  --xcodebuild-arg -allowProvisioningUpdates \
  --xcodebuild-arg OTHER_SWIFT_FLAGS='$(inherited) -DMUTATION_TESTING'
```

```yaml
xcodebuild-args:
  - -allowProvisioningUpdates
  - -xcconfig
  - Config/Mutation.xcconfig
```

- An argument that takes a value is two items: the flag, then its value.
- In the file, an item cannot contain a comma, since a list may also be written as one comma-separated value; pass such an argument on the command line.
- The arguments the tool sets itself are refused with exit code `1`: the actions (`build`, `build-for-testing`, `test`, `test-without-building`, `clean`, `archive`, `analyze`), `-scheme`, `-destination`, `-derivedDataPath`, `-workspace`, `-project`, `-xctestrun`, `-resultBundlePath`, `-only-testing`, `-parallel-testing-enabled` and `-collect-test-diagnostics`. Use the matching option of the tool instead.
- A package is refused too: SwiftPM builds take no `xcodebuild` argument.
- The arguments are part of what a cached verdict was made against: a run with other arguments tests every mutant again.

### Test plans

A scheme with a test plan (`.xctestplan`) runs as any other: `build-for-testing` writes one `.xctestrun` per plan of the scheme, and the tool runs the plan's **every configuration** on each mutant, so a plan with two configurations runs the tests twice per mutant and takes about twice as long. A mutant one configuration kills is killed once, and each killing test is named once.

With several plans the tool runs the **default** one, as `xcodebuild test` does. To run another, name it with `-testPlan`, which the build takes and selects the plan's `.xctestrun`:

```bash
swift-mutation-testing --scheme App --destination "platform=macOS" \
  --xcodebuild-arg -testPlan --xcodebuild-arg UnitTests
```

```yaml
xcodebuild-args:
  - -testPlan
  - UnitTests
```

`-testPlan` goes to every `xcodebuild` call that takes a scheme — the builds, and the test runs of incompatible mutants — and is left out of the `test-without-building -xctestrun` runs, which `xcodebuild` would refuse with it. When the build leaves several `.xctestrun` files and none is the default plan, the run stops and names them:

```
The build left several .xctestrun files and none is the default test plan: App_Full_macosx26.0-arm64.xctestrun, App_Smoke_macosx26.0-arm64.xctestrun. Pass --xcodebuild-arg -testPlan --xcodebuild-arg <name> to choose one.
```

### Run on iOS Simulator

```bash
swift-mutation-testing \
  --scheme MyApp \
  --destination "platform=iOS Simulator,name=iPhone 16"
```

### First-time output

```
  ✓ Discovery: 147 mutants (143 schematizable, 4 incompatible) in 2.3s

Building for testing...
  ✓ Built in 18.4s
  ✓ 3 simulators ready
    The clones' first boot keeps the machine busy for a few minutes; the first mutants take longer

Testing mutants...
  ✓ 1/147  NegateConditional  Calculator.swift:12
  ✗ 2/147  LogicalOperatorReplacement  Validator.swift:34
  ✓ 3/147  SwapTernary  FeatureFlags.swift:8
  ...

Results by file:
  Sources/Calculator.swift    score: 95.0%   killed: 19   survived: 1   timeout: 0   unviable: 0   no coverage: 0
  Sources/Validator.swift    score: 72.4%   killed: 21   survived: 8   timeout: 0   unviable: 0   no coverage: 0

Undetected mutants:
  Sources/Validator.swift:34:5   LogicalOperatorReplacement   survived
  Sources/Validator.swift:67:12   NegateConditional   survived
  ...

Overall mutation score: 85.3%
Detected: 122 (killed 122, timeout 0) / Undetected: 21 (survived 21, no coverage 0)
Killed: 122 / Survived: 21 / Timeouts: 0 / Unviable: 4 / NoCoverage: 0
Total duration: 5m 12s
```

A run, and `reproduce`, keep the Mac from idle sleep until they finish.

---

## Running inside Xcode

The tool can run from a **Run Script** phase of an aggregate target, so a build of that target tests the mutants and, with [`--diagnostics xcode`](#xcode-diagnostics---diagnostics-xcode), lists every undetected one in the issue navigator, each a click away from its line. The steps below were followed as written on a copy of `Fixtures/CalcApp` with Xcode 27.3; the interface is described by the names of its fields, since it changes between versions.

### Prerequisites

- A Mac that meets the [requirements](INSTALLATION.MD#requirements), with the tool [installed](INSTALLATION.MD) through Homebrew, mise or a downloaded binary.
- The **absolute path** of the binary. A script phase runs with Xcode's own `PATH`, which has neither Homebrew nor mise, so the bare name is `command not found`. Get the path from a terminal:

  ```bash
  which swift-mutation-testing
  # /opt/homebrew/bin/swift-mutation-testing          (Homebrew on Apple silicon)
  # /usr/local/bin/swift-mutation-testing             (downloaded binary, or Homebrew on Intel)
  mise which swift-mutation-testing                   # when installed with mise
  ```

- A scheme whose tests are unit tests, and a destination for them: `platform=macOS` for code that runs on macOS, or an installed simulator such as `platform=iOS Simulator,name=iPhone 16`. The tool builds and tests **that** scheme in a sandbox copy of the project; the aggregate target you are about to create is not part of it.

### 1. Create an aggregate target

In the project editor, press **+** under the list of targets (or **File › New › Target…**), choose **Aggregate** (under *Other*) and name it, for example, `MutationTesting`. Xcode creates a scheme with the same name. Leave the target alone otherwise: the app must not depend on it and it must not be in the test scheme's build list, or the tool's own build of the project would run the phase again inside the sandbox.

### 2. Add a Run Script phase

Select the aggregate target, open **Build Phases**, press **+** and choose **New Run Script Phase**. In the script field, with the path from `which`:

```sh
"/opt/homebrew/bin/swift-mutation-testing" "$SRCROOT" --scheme App --destination "platform=macOS" --diagnostics xcode --quiet
```

- `$SRCROOT` is the directory that holds the project or workspace; pass `--workspace App.xcworkspace` as well when the scheme lives in a [workspace](#run-an-xcode-workspace).
- Uncheck **Based on dependency analysis**, so the phase runs on every build of the target; it has no output files for Xcode to compare. Leave **For install builds only** unchecked.
- A committed `.swift-mutation-testing.yml` at `$SRCROOT` keeps the scheme and destination out of the script: `"/opt/homebrew/bin/swift-mutation-testing" "$SRCROOT" --diagnostics xcode --quiet` then reads them from the file, as the command line does.

### 3. Turn off User Script Sandboxing

In the aggregate target's **Build Settings**, set **User Script Sandboxing** (`ENABLE_USER_SCRIPT_SANDBOXING`) to **No**. New projects turn it on by default, and a sandboxed phase may read nothing under `$SRCROOT`: discovery finds no source file, the run stops with `Error: no mutants found under '…'` and the build fails. The setting is needed on this one target only.

### 4. Run it

Select the `MutationTesting` scheme and build (⌘B). The phase waits for the run: the first build takes as long as a first run from a terminal, since the project is built once in a kept sandbox and each mutant is tested; later builds reuse the sandbox, the coverage map and the cached verdicts, and a build where nothing changed ends in seconds, every verdict from the cache. The build log in the report navigator holds the tool's output, and the summary at its end. While the run goes, each undetected mutant is printed as one line of the build log and Xcode lists it in the issue navigator, under its file, as a warning:

```
/Users/me/App/Sources/Calculator.swift:4:43: warning: Mutant survived [RelationalOperatorReplacement]: > → >=
/Users/me/App/Sources/Logic.swift:2:46: warning: Mutant not covered by any test [RelationalOperatorReplacement]: >= → >
```

Stopping the build (⌘.) kills the phase, the tool and the `xcodebuild` it runs; nothing is left running.

### Reading the warnings

- **Mutant survived**: the tests that reach the line ran against the mutated code and all passed, so none checks the behaviour the mutant changed. The bracket names the operator; the text after the colon is the change, in the order original → mutant.
- **Mutant not covered by any test**: no test of the scheme runs that line. No assertion can fail there until a test reaches it.
- Killed, timed-out, crashed and unviable mutants print nothing; they are in the summary in the build log and in the reports.
- The full picture, every mutant with its verdict, is a report: add `--html-output "$SRCROOT/mutation-report.html"` to the script and open the file. [Mutation Results](MUTATION-RESULTS.md) explains every verdict.

### Recommendations

- **Start small.** `--include Sources/Payments/**`, or one file, keeps the first runs short and the navigator readable; widen the pattern as the survivors are dealt with. The scope is recorded in the reports.
- **Unit tests only.** A scheme with UI or integration tests makes every mutant cost their duration. Choose a scheme, or a [test plan](#test-plans), of unit tests: `--xcodebuild-arg -testPlan --xcodebuild-arg UnitTests` selects one plan of the scheme.
- **Keep `--quiet`.** The per-mutant progress lines are noise in a build log; the diagnostics and the summary stay.
- **Leave the quality gate to CI.** `--min-score`, `--baseline` and the other [gate options](#quality-gate) make a failing run exit with `2`, which Xcode shows as a failed build with `Command PhaseScriptExecution failed with a nonzero exit code`; the warnings are still listed. Inside Xcode the warnings are the point, so most setups run without a gate.
- **Build settings do no harm.** Xcode exports every build setting to the phase as an environment variable and the tool's `xcodebuild` inherits them; a run under that environment gives the same verdicts as one from a terminal, so nothing needs unsetting.

### Troubleshooting

| Symptom in the build log | Cause | Fix |
|---|---|---|
| `swift-mutation-testing: command not found` | The phase's `PATH` has no Homebrew or mise | Use the absolute path from `which swift-mutation-testing` |
| `…/Script-XXXX.sh: line 2: /usr/local/bin/swift-mutation-testing: No such file or directory` | The path in the script is not where the binary is | Run `which swift-mutation-testing` again and paste the result |
| `unknown option '--diagnostics'` | The installed version predates the option | Update the tool ([Installation](INSTALLATION.MD#updating)) |
| `Error: no mutants found under '…'; check --sources-path, --include, --exclude and the operators`, right after the build starts | User Script Sandboxing is on for the target, so the phase cannot read the sources | Set it to **No** on the aggregate target (step 3) |
| `found App.xcworkspace and Tools.xcworkspace at the project root; pass --workspace` | Several containers at `$SRCROOT` | Add `--workspace` or `--project` to the script |
| `Command PhaseScriptExecution failed with a nonzero exit code` after the summary | The run exited with `1` (a build or suite failure: the line above it says which) or `2` (the quality gate) | Fix what the line above names, or drop the gate from the script |
| `The build left several .xctestrun files and none is the default test plan: <UUID>.xctestrun, …` on a project with one test plan | A build stopped while a mutant was under test left the mutant's `.xctestrun` in the kept sandbox | Delete the kept sandboxes, `rm -rf "$TMPDIR/swift-mutation-testing"`, and build again |
| The build succeeds but no warning appears | Every mutant was killed, or `--diagnostics xcode` is missing from the script | Check the summary in the build log; add the option |

---

## Configuration File

Generate a starter file with:

```bash
swift-mutation-testing init
```

### Full reference

Every key the file accepts. `init` writes part of this layout, filling in what it detects and leaving the rest commented out: the container, `scheme`, `destination`, `xcodebuild-args`, `testing-framework` and `concurrency` lines only for an Xcode project, and never `test-launcher`, `quiet`, `timing`, `sources-path`, `keep-logs`, `operators` or `disabled-mutators`; `timeout-factor` only for a package. Comments show the default value for each optional field.

```yaml
# swift-mutation-testing configuration
# All settings are optional. CLI flags override file values.

# The .xcworkspace or the .xcodeproj to build, relative to the project (one of them)
# workspace: MyApp.xcworkspace
# project: MyApp.xcodeproj

scheme: MyApp
destination: platform=iOS Simulator,name=iPhone 16

# Arguments appended to every xcodebuild call (Xcode only)
# xcodebuild-args:
#   - -allowProvisioningUpdates

# Start every test process through this program, relative to the project (SwiftPM only)
# test-launcher: Scripts/test-launcher.sh

# Limit test execution to a specific target (recommended when the project has UI tests)
# test-target: MyAppTests

# Per-mutant test timeout in seconds (default: 120 Xcode, 30 SPM).
# A timeout on the first pass gets one retry at this limit.
timeout: 60

# SwiftPM multiplier for tests timed while collecting coverage. Set to 0 to disable.
# timeout-factor: 4

# Build timeout in seconds (default: 120)
# build-timeout: 240

# Number of parallel workers (default: max(1, CPU count - 1))
# concurrency: 4

# Which testing library a mutant's tests run with: xctest or swift-testing (default: swift-testing)
# testing-framework: swift-testing

# Disable result cache (re-runs all mutants on every execution)
# no-cache: true

# Build every sandbox from scratch instead of keeping built ones between runs
# no-warm-sandbox: true

# Suppress progress output
# quiet: true

# Print how the run's time splits between its phases
# timing: true

# Directory for source discovery, or a single .swift file (default: the project path)
# sources-path: Sources

# Report output paths
# output: mutation-report.json
# html-output: mutation-report.html
# sonar-output: sonar-mutation-report.json
# sarif-output: mutation-report.sarif
# markdown-output: mutation-summary.md

# Write each mutant's captured test output to <dir>/<mutant-id>.log
# keep-logs: .mutation-logs

# Files to leave out: a glob (**/Generated/**) or a fragment of the path (/Generated/)
# exclude:
#   - "**/Generated/**"

# Calls RemoveSideEffects never removes: a function name (log) or a dotted callee (Logger.log)
# exclude-calls:
#   - log

# Quality gate — a failed gate exits with code 2
# min-score: 80
# Baseline written by --write-baseline, relative to the project
# baseline: .swift-mutation-testing-baseline.json
# max-score-drop: 2
# max-new-survivors: 0
# Mutants killed or timed out without the mutated code running
# max-integrity-warnings: 0
# Final timeouts and kills without confirmed activation, counted once per mutant
# max-inconclusive: 0

# Operators up to this tier run: default or experimental.
# operator-tier: default

# Or the operators to run, whatever their tier; or the ones to leave out of the tier's set
# operators: NegateConditional, SwapTernary
# disabled-mutators: SwapTernary

# Mutation operators — set active: false to disable
mutators:
  - name: RelationalOperatorReplacement
    active: true
  - name: BooleanLiteralReplacement
    active: true
  - name: LogicalOperatorReplacement
    active: true
  - name: ArithmeticOperatorReplacement
    active: true
  - name: NegateConditional
    active: true
  - name: SwapTernary
    active: true
  - name: RemoveSideEffects
    active: true
  - name: SwapRangeOperator
    active: true
  - name: RemoveVoidFunctionBody
    active: true
  - name: CompoundAssignmentReplacement
    active: true
  - name: SwapSwitchCaseBodies
    active: true
```

### File syntax

The file is read line by line, not by a full YAML parser:

- A key is `key: value` at the start of a line. Keys are kebab-case, as in the table below. A key the tool does not know is ignored with a warning (`Warning: unknown key 'treshold' in .swift-mutation-testing.yml is ignored`), so a misspelt key does not pass unnoticed.
- A list is either `- item` lines under the key or one comma-separated value (`exclude: /Generated/, /Vendor/`).
- `#` starts a comment at the start of a line or after a space, outside quotes, so `timeout: 60  # seconds` reads `60`. Quotes around a value are removed.
- Values are checked before anything runs, and a bad one stops with exit code `1`, naming the key: `timeout` and `build-timeout` must be positive numbers, `timeout-factor` a finite number of 0 or more, `concurrency` a whole number of at least 1, `min-score` between 0 and 100, `max-score-drop` 0 or more, `max-new-survivors`, `max-integrity-warnings` and `max-inconclusive` whole numbers of 0 or more. A key written with no value, such as `min-score:`, `timeout:`, `quiet:` or `scheme:`, is rejected too, even when the same setting is given on the command line, because ignoring it would silently switch a limit off or fall back to a default. A key that takes a list is not empty when it has `- item` lines under it. A bad value in the file is rejected even when a flag sets the same thing, so `quiet: maybe` or `timeout: soon` fails with `--quiet` or `--timeout 60` too. `no-cache`, `no-warm-sandbox`, `quiet` and `timing` take `true`/`false`, `yes`/`no` or `on`/`off`.

### Field reference

| Field | Type | Default | Description |
|---|---|---|---|
| `scheme` | String | — | Xcode scheme to build and test (required for Xcode projects, omit for SPM) |
| `destination` | String | — | `xcodebuild` destination specifier (required for Xcode projects, omit for SPM) |
| `workspace` | String | the root's one container | The `.xcworkspace` to build, relative to the project. See [Run an Xcode workspace](#run-an-xcode-workspace) |
| `project` | String | the root's one container | The `.xcodeproj` to build, relative to the project. Not together with `workspace` |
| `xcodebuild-args` | List | `[]` | Arguments appended to every `xcodebuild` call, Xcode only. See [Extra xcodebuild arguments](#extra-xcodebuild-arguments) |
| `test-launcher` | String | — | A program every test process starts through, SwiftPM only, relative to the project unless absolute. For a package whose tests need a wrapper such as a sandbox or a resource limit; on an Xcode project it is a usage error |
| `test-target` | String | — | Limit test execution to this target: on a package, the test target whose bundle runs — `Tests/<target>/` builds `<target>.xctest`; on an Xcode project, `-only-testing` |
| `testing-framework` | String | `swift-testing` | `xctest` or `swift-testing` |
| `timeout` | Number | `120` (Xcode) / `30` (SPM) | Per-mutant test timeout in seconds. Unmeasured schema runs allow twice this on the first pass |
| `timeout-factor` | Number | `4` | SwiftPM baseline multiplier. Use a finite number of at least 0. Zero disables it |
| `build-timeout` | Number | `120` | Build timeout in seconds |
| `concurrency` | Number | `max(1, CPUs − 1)` | Parallel test workers, at least 1. Xcode on `platform=macOS`, and XCTest on a simulator, run one — see [Parallelism](#parallelism) |
| `no-cache` | Boolean | `false` | Disable result caching, and with it the [coverage map](#which-tests-a-mutant-runs) |
| `no-warm-sandbox` | Boolean | `false` | Build every sandbox from scratch instead of keeping built ones between runs |
| `quiet` | Boolean | `false` | Suppress progress output |
| `output` | String | — | Path for Stryker-compatible JSON report |
| `html-output` | String | — | Path for the HTML report |
| `sonar-output` | String | — | Path for a SonarQube generic issue import report: undetected mutants as issues, read with `sonar.externalIssuesReportPaths` |
| `sarif-output` | String | — | Path for the SARIF 2.1.0 report of undetected mutants |
| `markdown-output` | String | — | Path for a Markdown summary, for CI job summaries |
| `keep-logs` | String | — | Directory for per-mutant test output logs, for `baseline.log` when the unmutated project does not build or its suite fails, and for `timing.json` |
| `timing` | Boolean | `false` | Print how the run's time splits between its phases after the summary. See [Time by phase](#time-by-phase) |
| `diagnostics` | String | — | `xcode`: print one Xcode-readable warning per undetected mutant as its verdict arrives. See [Xcode diagnostics](#xcode-diagnostics---diagnostics-xcode) |
| `sources-path` | String | project root | Directory for Swift source file discovery, or a single `.swift` file to mutate alone |
| `exclude` | List | `[]` | Files to skip: globs, or fragments of the path. See [Excluding files](#excluding-files). `exclude-patterns` is read as the same key |
| `include` | List | `[]` | Mutate only the files a pattern matches; the exclusions still apply. See [Including files](#including-files) |
| `exclude-calls` | List | `[]` | Calls `RemoveSideEffects` never removes: function names or dotted callees. See [Excluding calls](#excluding-calls) |
| `disabled-mutators` | List | `[]` | Operator identifiers to skip — deny-list alternative to the `mutators` block |
| `mutators` | Block | — | Operator list with per-entry `active: true/false` (generated by `init`); `active: false` leaves the operator out of the tier's set |
| `operators` | List | the tier's set | Allowlist of operator identifiers, run whatever their tier |
| `operator-tier` | String | `default` | Run the operators up to this tier: `default` or `experimental`. See [OPERATORS.md](OPERATORS.md) |
| `min-score` | Number | — | Fail the run (exit code 2) when the score is below this, 0–100. See [Quality Gate](#quality-gate) |
| `baseline` | String | — | Baseline file to compare with, relative to the project |
| `max-score-drop` | Number | — | Fail when the score is more than this many points below the baseline's. Needs `baseline` |
| `max-new-survivors` | Number | — | Fail when more than this many undetected mutants are not in the baseline. Needs `baseline` |
| `max-integrity-warnings` | Number | — | Fail when more than this many mutants were killed or timed out without the mutated code running |
| `max-inconclusive` | Integer | — | Maximum number of inconclusive mutants allowed on `run` or `merge` (0 or more) |

### Operator identifiers

| Identifier | What it mutates |
|---|---|
| `RelationalOperatorReplacement` | `>` `>=` `<` `<=` `==` `!=` |
| `BooleanLiteralReplacement` | `true` ↔ `false` |
| `LogicalOperatorReplacement` | `&&` ↔ `\|\|` |
| `ArithmeticOperatorReplacement` | `+` `-` `*` `/` `%` |
| `NegateConditional` | wraps conditions in `!()` |
| `SwapTernary` | swaps ternary branches |
| `RemoveSideEffects` | removes standalone function call statements, except the ones `exclude-calls` names |
| `SwapRangeOperator` | `...` ↔ `..<` between two operands |
| `RemoveVoidFunctionBody` | empties the body of a function that returns nothing |
| `CompoundAssignmentReplacement` | `+=` ↔ `-=`, `*=` ↔ `/=` |
| `SwapSwitchCaseBodies` | swaps the bodies of two adjacent `switch` cases whose patterns bind nothing |

### Operator tiers

Every operator has a tier — `default` or `experimental` — assigned from measured data in [OPERATORS.md](OPERATORS.md); `swift-mutation-testing operators` prints each operator with its tier (see [Listing the operators](#listing-the-operators)). A run takes the operators up to a tier: `default` is the small set (`LogicalOperatorReplacement`, `NegateConditional`, `SwapTernary`), and `experimental` adds `BooleanLiteralReplacement`, `RelationalOperatorReplacement`, `RemoveSideEffects` and `ArithmeticOperatorReplacement` — high kill rates, but between a quarter and a third of their survivors are equivalent mutants. The default is `default`. Before tiers existed every operator ran, so a score from an older version and one from this one are not comparable; `--operator-tier experimental` gives the old set. Until 2027-01-01 a third tier, `conservative`, named the same set as `default`; it was merged into `default`, and naming it is now a usage error that says so.

```yaml
operator-tier: experimental
```

The same choice on the command line is `--operator-tier experimental`.

### Operator configuration formats

Besides the tier, there are two ways to configure operators in the YAML file.

**`mutators` block** (generated by `init`) — deny-list style. Set `active: false` on the entries you want to skip; `active: true` leaves the tier's set as it is, so it does not add an operator the tier leaves out:

```yaml
mutators:
  - name: RelationalOperatorReplacement
    active: true
  - name: RemoveSideEffects
    active: false   # this operator will be skipped
```

**`operators` list** — allow-list style. Only the listed operators run; everything else is skipped:

```yaml
operators:
  - RelationalOperatorReplacement
  - BooleanLiteralReplacement
```

How the three settings combine, on the command line and in the file:

1. An explicit list — `--operator` or `operators` — runs exactly those operators, whatever their tier. The command line wins over the file.
2. Otherwise the tier's set runs — `--operator-tier`, else `operator-tier`, else `default` — minus every operator disabled by `--disable-mutator`, `disabled-mutators` or `active: false`, from the command line and the file alike. In one file, a `mutators` block with at least one `active: false` entry replaces the `disabled-mutators` key rather than adding to it. Disabling every operator of the tier is a usage error, exit code `1`; choose a larger `--operator-tier` instead.

Identifiers are case-sensitive, and one that names no operator is ignored without a warning: a list in which no name matches finds no mutant, and the run ends with exit code `1`.

---

## CLI Reference

### Subcommands

```bash
swift-mutation-testing [run] [project-path] [options]      # discover and test every mutant (the default)
swift-mutation-testing init [project-path]                 # generate .swift-mutation-testing.yml
swift-mutation-testing plan [project-path] [--output plan.json]  # write the plan (default: plan.json)
swift-mutation-testing run [project-path] --plan plan.json [--shard i/n]
swift-mutation-testing merge result.json... --plan plan.json [--project-path path] --output merged.json
swift-mutation-testing reproduce <fingerprint|id> [project-path] [--plan plan.json]
swift-mutation-testing operators [<identifier>]            # list the operators, or describe one
swift-mutation-testing --version
swift-mutation-testing --help
```

`plan`, `run --plan`, `--shard`, `merge` and `reproduce` are described under [Plans](#plans); `operators` under [Listing the operators](#listing-the-operators).

A directory named like a command — `plan`, `merge`, `reproduce`, `operators` — is read as the command when it is the first word. Name such a project as `./operators`.

### Listing the operators

`swift-mutation-testing operators` prints one line per operator, in the order discovery runs them: identifier, tier and a one-line summary. It reads no configuration and no project file, prints nothing else, and exits with `0`:

```
RelationalOperatorReplacement  experimental  Relational operator replacement
BooleanLiteralReplacement      experimental  Boolean literal replacement
LogicalOperatorReplacement     default       Logical operator replacement
ArithmeticOperatorReplacement  experimental  Arithmetic operator replacement
NegateConditional              default       Negate conditional
SwapTernary                    default       Swap ternary
RemoveSideEffects              experimental  Remove side effects
SwapRangeOperator              experimental  Swap closed and half-open ranges
RemoveVoidFunctionBody         experimental  Remove the body of a Void function
CompoundAssignmentReplacement  experimental  Compound assignment replacement
SwapSwitchCaseBodies           experimental  Swap the bodies of two adjacent switch cases
```

With an identifier, it describes that operator: tier, summary, what it changes and what a survivor usually means, and whether it is left out of `while` and `repeat` bodies because it could keep a loop from ending:

```
$ swift-mutation-testing operators SwapTernary
SwapTernary
  Tier:         default
  Summary:      Swap ternary
  Explanation:  Swaps the two results of a ternary expression. A survivor usually means they are never told apart.
  Loop-risky:   no
```

An identifier no operator has is a usage error (`unknown operator 'Foo'; run 'swift-mutation-testing operators' to list them`, exit code `1`), and so is a second argument or any option. The output comes from the operator registry itself, so it always matches what a run would do; the kill rates and equivalent-mutant rates measured per operator stay in [OPERATORS.md](OPERATORS.md).

### Options

```bash
swift-mutation-testing [project-path] [options]
```

| Option | Description |
|---|---|
| `--scheme <scheme>` | Xcode scheme to build and test (required for Xcode, omit for SPM) |
| `--destination <destination>` | `xcodebuild` destination specifier (required for Xcode, omit for SPM) |
| `--workspace <path>` | The `.xcworkspace` to build, relative to the project; overrides the `workspace` or `project` key |
| `--project <path>` | The `.xcodeproj` to build, relative to the project; not together with `--workspace` |
| `--xcodebuild-arg <arg>` | Append an argument to every `xcodebuild` call (repeatable, Xcode only). See [Extra xcodebuild arguments](#extra-xcodebuild-arguments) |
| `--test-launcher <path>` | Start every test process through this program (SwiftPM only; relative to the project). See `test-launcher` in the [field reference](#field-reference) |
| `--target <test-target>` | Limit test execution to this test target: its bundle on a package, `-only-testing` on an Xcode project |
| `--testing-framework <fw>` | `xctest` or `swift-testing` — which library a mutant's tests are run with (default: `swift-testing`). Auto-detected by `init`; on an SPM package the probe drops a library that has no tests anyway |
| `--timeout <seconds>` | Per-mutant test timeout, a positive number (default: 120 Xcode, 30 SPM) |
| `--timeout-factor <number>` | Scale [SwiftPM first attempts](#per-mutant-timeouts) by the baseline test times (default 4, 0 disables) |
| `--build-timeout <seconds>` | Build timeout, a positive number (default: 120). Sandboxes never inherit the project's `.build` or `DerivedData`, so the first build of a [kept sandbox](#kept-sandboxes), and every build under `--no-warm-sandbox`, is cold |
| `--concurrency <n>` | Parallel workers, at least 1 (default: CPUs − 1). Resolved to 1 for Xcode on `platform=macOS` and for XCTest — see [Parallelism](#parallelism) |
| `--no-cache` | Disable result caching — no verdict, duration or [coverage map](#which-tests-a-mutant-runs) is read from the cache, and none is written back |
| `--no-warm-sandbox` | Remove the sandboxes the project keeps in `$TMPDIR` between runs and build from scratch. See [Kept sandboxes](#kept-sandboxes) |
| `--keep-logs <dir>` | Write each mutant's captured test output to `<dir>/<mutant-id>.log`, and the output of an unmutated build or suite that fails to `<dir>/baseline.log` |
| `--output <path>` | Write Stryker-compatible JSON report |
| `--html-output <path>` | Write the HTML report |
| `--sonar-output <path>` | Write a SonarQube generic issue import report (import it with `sonar.externalIssuesReportPaths`, not as coverage) |
| `--sarif-output <path>` | Write a SARIF 2.1.0 report of undetected mutants |
| `--markdown-output <path>` | Write a Markdown summary of the run and the quality gate |
| `--sources-path <path>` | Directory for source discovery, or a single `.swift` file — the quick way to re-check one file after adding a test. The usual exclusions still apply |
| `--exclude <pattern>` | Leave out the files a glob or a path fragment matches (repeatable). See [Excluding files](#excluding-files) |
| `--include <pattern>` | Mutate only the files a glob or a path fragment matches (repeatable); the exclusions still apply. See [Including files](#including-files) |
| `--exclude-call <name>` | A call `RemoveSideEffects` never removes: a function name (`log`) or a dotted callee (`Logger.log`) (repeatable). See [Excluding calls](#excluding-calls) |
| `--operator-tier <tier>` | Run the operators up to this tier: `default` or `experimental` (default: `default`) |
| `--operator <id>` | Run only this operator, whatever its tier (repeatable) |
| `--disable-mutator <id>` | Leave this operator out of the tier's set (repeatable) |
| `--quiet` | Suppress progress output |
| `--timing` | Print how the run's time splits between its phases, after the summary. See [Time by phase](#time-by-phase) |
| `--diagnostics <style>` | Print one warning per undetected mutant as its verdict arrives, in a style an editor reads as an issue; only `xcode` exists. See [Xcode diagnostics](#xcode-diagnostics---diagnostics-xcode) |
| `--min-score <0-100>` | Fail the run (exit code 2) when the score is below this |
| `--baseline <path>` | Baseline to compare with, relative to the project |
| `--max-score-drop <points>` | Fail when the score is more than this many points below the baseline's |
| `--max-new-survivors <n>` | Fail when more than `n` (0 or more) undetected mutants are not in the baseline |
| `--max-integrity-warnings <n>` | Fail when more than `n` (0 or more) mutants were killed or timed out without the mutated code running |
| `--max-inconclusive <n>` | Allow at most `n` mutants with a final timeout or a kill without confirmed activation. Accepts integers of 0 or more |
| `--write-baseline <path>` | Write this run's baseline, relative to the project. Command line only |
| `--plan <plan.json>` | `run`: execute this plan instead of discovering, refusing it if the code changed. `merge`, `reproduce`: the plan to work from |
| `--shard <i/n>` | `run --plan` only: run the i-th of n slices of the plan, split by file |
| `--project-path <path>` | `merge` only: the project the merged report describes (default: the current directory) |
| `--version` | Print the version, the architecture it was built for and the major version of the macOS it runs on (`swift-mutation-testing 1.7.1 [arm64-macos15]`), and exit |
| `--help`, `-h` | Print the usage and exit (as the first argument) |

An option the tool does not know, a missing value, or a value of the wrong kind stops the run with exit code `1` before anything is built.

Report paths (`--output`, `--html-output`, `--sonar-output`, `--sarif-output`, `--markdown-output`) and `--keep-logs` are relative to the current directory; `--baseline` and `--write-baseline` are relative to the project. A report that cannot be written is a warning, not an error: the other reports are still written and the exit code is unchanged.

### Common invocations

```bash
# Run with config file (no extra flags needed)
swift-mutation-testing

# Override scheme and destination
swift-mutation-testing --scheme MyApp --destination "platform=macOS"

# Limit to a single test target
swift-mutation-testing --target MyAppTests

# Run only two operators
swift-mutation-testing \
  --operator RelationalOperatorReplacement \
  --operator BooleanLiteralReplacement

# Disable one operator, keep the rest
swift-mutation-testing --disable-mutator RemoveSideEffects

# Run every operator, including the experimental ones
swift-mutation-testing --operator-tier experimental

# Exclude generated code
swift-mutation-testing --exclude "Sources/Generated/**"

# Keep RemoveSideEffects away from the logging calls
swift-mutation-testing --operator-tier experimental --exclude-call log --exclude-call Analytics.track

# Generate all report formats
swift-mutation-testing \
  --output mutation-report.json \
  --html-output mutation-report.html \
  --sonar-output sonar.json \
  --sarif-output mutation-report.sarif \
  --markdown-output mutation-summary.md

# Suppress progress output (useful in CI)
swift-mutation-testing --quiet

# Invalidate cache and run fresh
swift-mutation-testing --no-cache
```

---

## Plans

A run decides everything it will do before it builds anything: which files, which mutants, in which order. A **plan** writes that decision down — `swift-mutation-testing plan` — and `run --plan` executes it, on this machine or another, in one piece or in slices. The plain run without a plan still works exactly as before; it makes a plan in memory and runs it at once, so there is one path from mutants to verdicts whichever way you go.

A plan has no absolute path and no execution option in it: timeout, concurrency, cache and reports belong to the run. Two plans of the same code are the same bytes wherever they are made, and every result file names the plan it ran, so results can be joined and checked.

### Writing a plan

```bash
swift-mutation-testing plan --output plan.json
```

Discovery runs as in a normal run — the configuration file, `--sources-path`, `--include`, `--exclude`, `--operator-tier`, `--operator` and `--disable-mutator` all apply — and the plan is written instead of built, to `--output`, or `plan.json` without it. A scope with no mutant writes no plan and exits with `1`. It is small enough to review in a pull request: one entry per mutant, with its file, position, operator, change and fingerprint, plus the SHA-256 of every source file in scope.

```json
{
  "files" : [ { "path" : "Sources/Foo.swift", "sha256" : "…" } ],
  "formatVersion" : 2,
  "mutants" : [
    {
      "column" : 17, "description" : "&& → ||", "file" : "Sources/Foo.swift", "fingerprint" : "3f2a…",
      "line" : 42, "operator" : "LogicalOperatorReplacement", "original" : "&&", "replacement" : "||",
      "replacementKind" : "binaryOperator", "schematizable" : true, "utf8End" : 1026, "utf8Start" : 1024
    }
  ],
  "project" : { "type" : "spm" },
  "scope" : { "excludeCalls" : [], "excludePatterns" : [], "includePatterns" : [], "operators" : ["LogicalOperatorReplacement", "NegateConditional", "SwapTernary"], "sourcesPath" : "Sources" },
  "toolVersion" : "1.7.1"
}
```

Keys are sorted, and a key with no value is left out: an Xcode plan's `project` adds `scheme`, `destination` and the `workspace` or `xcodeProject` it builds, and `testTarget` appears when one is set.

### Running a plan

```bash
swift-mutation-testing run --plan plan.json --output result.json
```

The project, test target and scope come from the plan; the command line and the configuration file still set the execution options. Before anything is built, every file of the plan is hashed again: if one changed, the run stops with `plan is stale: Sources/Foo.swift changed since the plan was made; make the plan again`. A plan never runs over code other than the code it describes. The `toolVersion` in the plan is information, not a requirement; the `formatVersion` is checked, and a plan of format 1, from before 1.9.0, is refused with `make it again`: its fingerprints are of an older scheme.

### Sharding

```bash
swift-mutation-testing run --plan plan.json --shard 1/4 --output result-1.json
swift-mutation-testing run --plan plan.json --shard 2/4 --output result-2.json
# … on as many machines as there are shards
```

`--shard i/n` runs the i-th of n slices. The plan is split **by file**: all the mutants of a file go to one shard, so each shard builds one schema holding only its mutants and no file is built twice. Files are taken in path order and each goes to the shard with the fewest mutants so far, so the same plan and the same `n` always give the same slices; the balance is approximate, and a file with more mutants than its share still goes whole to one shard. A shard with no file is a valid, empty run.

### Merging

```bash
swift-mutation-testing merge result-1.json result-2.json result-3.json result-4.json \
    --plan plan.json --output mutation-report.json --html-output mutation-report.html
```

`merge` joins the shards' JSON reports into the reports of the whole run — every format, and the [quality gate](#quality-gate) runs over the merged result. Three rules, each an error:

- every result must come from the same plan (each report carries `config.planSha256`);
- no mutant may have a verdict in two results;
- every mutant of the plan must have a verdict. A missing shard is reported with the mutants it would have covered, and no score is given: a score over part of the plan would not be the number a single run gives.

`merge` reports on the project in the current directory, or on the one `--project-path <path>` names: its sources are embedded in the reports and its configuration file applies, so they must be the plan's sources. The result files are the positional arguments, which is why the project is a flag here.

### GitHub Actions matrix

```yaml
jobs:
  plan:
    runs-on: macos-15
    steps:
      - uses: actions/checkout@v6
      - run: brew tap ericodx/homebrew-tools && brew install swift-mutation-testing
      - run: swift-mutation-testing plan --output plan.json --quiet
      - uses: actions/upload-artifact@v4
        with: { name: plan, path: plan.json }

  shard:
    needs: plan
    runs-on: macos-15
    strategy:
      matrix: { shard: [1, 2, 3, 4] }
    steps:
      - uses: actions/checkout@v6
      - run: brew tap ericodx/homebrew-tools && brew install swift-mutation-testing
      - uses: actions/download-artifact@v4
        with: { name: plan }
      - run: swift-mutation-testing run --plan plan.json --shard ${{ matrix.shard }}/4 --output result-${{ matrix.shard }}.json --quiet
      - uses: actions/upload-artifact@v4
        with: { name: result-${{ matrix.shard }}, path: result-${{ matrix.shard }}.json }

  merge:
    needs: shard
    runs-on: macos-15
    steps:
      - uses: actions/checkout@v6
      - run: brew tap ericodx/homebrew-tools && brew install swift-mutation-testing
      - uses: actions/download-artifact@v4
        with: { name: plan }
      - uses: actions/download-artifact@v4
        with: { pattern: result-*, merge-multiple: true }
      - run: |
          swift-mutation-testing merge result-*.json --plan plan.json \
            --output mutation-report.json --markdown-output mutation-summary.md \
            --baseline .swift-mutation-testing-baseline.json --max-new-survivors 0
```

The shards must check out the same commit the plan was made from; a different commit is a stale plan, and the shard says so.

### Resuming an interrupted run

Every verdict is written down the moment it is known, in two places. A run that ends early — `Ctrl+C`, a crash, a lost machine — leaves its verdicts behind, and the next run continues with the mutants that have none. Nothing to pass.

- **The cache's journal** (`.swift-mutation-testing-cache/journal.jsonl`) serves every run, planned or not. It is the cache doing its job, so it does not exist under `--no-cache`.
- **The plan's journal** (`.swift-mutation-testing-cache/plans/<plan hash>[-<i>-of-<n>].jsonl`) serves `run --plan`: one per plan and shard, read by the next `run --plan` of the same plan and shard, which runs only the mutants it has no verdict for (`✓ Resumed 4 verdicts from an interrupted run of this plan`) and removes the journal when it finishes. It is kept even under `--no-cache`: it holds only the progress of a run that did not finish, over files the plan's hashes pin, so a finished run leaves nothing behind and the next one measures everything again.

### Reproducing one mutant

```bash
swift-mutation-testing reproduce 3f2a9c1e --plan plan.json
swift-mutation-testing reproduce swift-mutation-testing_12      # by the id in a report, plan made in memory
```

`reproduce` runs one mutant — by fingerprint, by a prefix of it that fits one mutant, or by its report id — the way an investigation needs it: the whole suite, not the targeted tests first; no stop at the first failing test; the sandbox left in place. It prints the sandbox's path, the line before and after the mutation, the complete test output, and the verdict with its reason. The sandbox stays until the next run's sweep of orphaned sandboxes removes it; copy it if you need it longer.

---

## Parallelism

`--concurrency` is the number of mutants tested at once:

| Run | Workers |
|---|---|
| SPM package | `--concurrency` |
| Xcode scheme on a simulator destination, Swift Testing | `--concurrency`, one simulator clone each |
| Xcode scheme on a simulator destination, XCTest | 1 |
| Xcode scheme on `platform=macOS` | 1 |

A package's mutants run the compiled test bundles directly, not through `swift test`, so the workers do not queue on the lock SwiftPM takes on `.build`. An Xcode run on a simulator destination gives each worker a simulator of its own: the destination's simulator is shut down and cloned once per worker (`✓ 3 simulators ready`), and the clones are deleted when the run ends; clones a crashed run left behind are deleted at the start of the next one. A destination with no `platform=`, or with a `Simulator` platform, counts as a simulator; `platform=macOS` has nothing to clone.

The clones are made and booted while the schema builds; `Workers` in the [time by phase](#time-by-phase) is how long the run still waited for them once the build was done.

Each clone copies the simulator's data, one clone at a time, each within a minute plus half a minute per GB of that data: a device Xcode has used for a while can hold gigabytes, and eight clones of a 5 GB one take over a minute, where clones of a fresh device take a second. A clone that fails or runs past its time ends the run with exit code `1` and, when the size could be measured, names it:

```
Error: Failed to clone simulator <udid>. Its data holds 5.0 GB, which every clone copies: `xcrun simctl erase <udid>` or a dedicated device clones faster.
```

A clone that does not boot ends it with `Error: Simulator <udid> did not boot within the expected time.` The clones' first boot keeps the machine busy for a few minutes — the readiness line says so — and the first mutants take longer while it lasts.

`--concurrency` is resolved down to 1 for the last two rows rather than accepted and quietly ignored, so the number the configuration reports is the number of mutants actually tested at once.

**The workers of a package share one sandbox.** Every worker runs the same compiled test bundles from the same sandbox, with the same working directory, the same temporary directory and the same `#filePath` paths, so a test runs at the same time as copies of itself in other processes. That asks more of a suite than `swift test --parallel`, which runs each test once. A test that writes a file at a fixed path — a fixture next to its source found through `#filePath`, a fixed name under `NSTemporaryDirectory()`, a file relative to the working directory — can then fail because another worker deleted or overwrote it. When the mutated code ran in that process, the failure is recorded as a kill like any other: no integrity warning and no reason in the report. On macOS, setting `TMPDIR` would not separate them: `NSTemporaryDirectory()` and `FileManager.default.temporaryDirectory` ignore it and return the user's temporary directory. Give each test's files a unique name or a directory of its own (a `UUID` in the path), or run with `--concurrency 1` (or `concurrency: 1` in `.swift-mutation-testing.yml`); a kill that disappears with one worker came from this. See [Mutation Results](MUTATION-RESULTS.md#killed-).

Two passes use fewer workers: mutants that timed out in the parallel pass are run again on half the machine's cores (never more than `--concurrency`, at least 1), and incompatible mutants are built and tested on half of the workers (at least 1, and on a simulator destination no more than there are simulators), each worker with a sandbox of its own that it builds once and then rebuilds incrementally for each mutant it takes from the shared queue. The first of them reuses the schema's sandbox; the others are [kept between runs](#kept-sandboxes). See [Mutation Results](MUTATION-RESULTS.md#performance-implications).

The parallel pass orders the mutants by the test durations the cache remembers. A mutant with no remembered duration goes first — among those, the `NegateConditional` and `RelationalOperatorReplacement` mutants of a `while` or `repeat` condition, since those are the ones that loop — and the mutants with a remembered duration follow, slowest first. A mutant that looped last time timed out, so its verdict is not cached but its duration is: it starts before the faster ones and does not hold a worker at the end of the pass while the rest sit idle. Under `--no-cache` no duration is known, and the loop-condition mutants go first.

---

## Which tests a mutant runs

The baseline — the unmutated suite run once against the schema build, before any mutant — also records which tests reach each function that holds a mutant. That **coverage map** decides what each mutant of the schema runs:

- A mutant in a function no test reached is reported **no coverage** without launching anything: no test could have run its code.
- A mutant in a function some tests reached runs only those tests: on an Xcode project, one `-only-testing` per test (within `--target` when it is set); on a package, only those tests, in the bundles that hold them. A pass of those tests is the verdict.
- A mutant the map does not place — outside a function body, or in a function that also ran outside any test — runs as it does without a map: on a package, the `<File>Tests` suite of a `<File>Tests.swift` test file first, when its source file is `<File>.swift`, and the whole suite when that suite does not detect it; on an Xcode project, the whole suite, or `--target`.

The map is stored with the cache, in `.swift-mutation-testing-cache/metadata.json`, and reused while the test files and the sources in scope are unchanged; a run with any of them changed records it again in its baseline. On an Xcode project, the baseline that records the map runs its tests one at a time (`-parallel-testing-enabled NO`). Under `--no-cache` no map is recorded or read, so every mutant launches its tests. `reproduce` ignores the map and runs the whole suite. A mutant the map reports as no coverage still gets a `--keep-logs` file, with `activated: no` and no test output.

### Per-mutant timeouts

When SwiftPM collects a fresh coverage map, the passing baseline also times the tests. If every test that reaches a mutant has a reliable time, the first attempt gets one budget across all its test processes. Multiply the sum of those times by `--timeout-factor` (default 4), add 3 seconds per process, apply a 10-second minimum, then cap the result at `--timeout`. For example, two seconds of tests in one process get 11 seconds with the default settings.

Set `--timeout-factor 0` or `timeout-factor: 0` in the configuration file to disable this calculation while keeping coverage collection. The command line takes precedence. Unmeasured schema runs allow twice `--timeout` on the first pass. This includes runs that reuse a coverage map, have incomplete timing, use `--no-cache`, or run through Xcode. Baseline test times last only for the current run.

If a schema mutant times out, it runs again from the beginning after the parallel pass finishes, with the full `--timeout`. Only the retry decides the verdict. When only one mutant is left to run, it runs once with the plain `--timeout` and a timeout is its verdict, so the baseline times do not shorten that attempt. Mutants rebuilt individually keep separate build and test limits.

## Kept sandboxes

A run never builds in the project itself: it builds a copy — a sandbox of symlinks to the project's Swift files and copies of everything else, with the schematized or mutated ones written in — in `$TMPDIR/swift-mutation-testing` (the Foundation temporary directory when `TMPDIR` is unset or empty). Those sandboxes are kept between runs, one per project and slot (`warm-<project key>-<n>`, the key a hash of the project's path): the schema's sandbox, and one for each further worker of the incompatible mutants. The next run of the same project refreshes the links, rewrites only the files whose content changed and builds on top of the build that is already there, so the schema build and the builds of the incompatible mutants are incremental rather than cold. A build that fails without an error in a file under the sandbox — a stale build state rather than a mutant that does not compile — has its `.build` and `.xmr-derived-data` removed and runs once more from scratch.

Each slot is locked while a run uses it, so two runs of the same project at once take different slots; the lock goes with the process, so a run that crashed leaves nothing locked. Each kept sandbox holds a full build of the project with its tests — a `.build` for a package, a derived data directory for an Xcode project — so `$TMPDIR/swift-mutation-testing` grows by that much per slot and stays that size between runs.

A kept sandbox is removed in three cases, and never for its age or size. `--no-warm-sandbox` (or `no-warm-sandbox: true`) removes the project's kept sandboxes before the run, except a slot another run holds, and uses throwaway sandboxes, as `reproduce` always does. Every `run` and `reproduce` starts by sweeping the kept sandboxes of projects that no longer exist: each slot records the path of its project, and a slot whose project directory is gone — deleted, moved or renamed — is removed, unless a run holds it; a slot from before 1.9.0 has no record and is removed when none of its links to the project resolves any more, which is what a deleted project leaves. And you can delete `$TMPDIR/swift-mutation-testing` yourself when no run is active, to reclaim the space of every project at once. A moved project gets a cold build on its next run and a fresh slot under its new path. macOS also removes what `$TMPDIR` has not used for three days.

## Output Formats

### Time by phase

`--timing` (or `timing: true`) prints, after the summary, how long each phase of the run took, in this order: discovery, the sandbox, the schema build and its narrowing rounds, the check that the unmutated project builds, the workers (the time waited, after the build, for the simulator pool, which is cloned and booted while the schema builds), the baseline, the check of the unmutated suite, the three passes over the schematized mutants (`Mutants`, `Stragglers`, `Kills without activation`), the fallback builds, the warm sandboxes and the incompatible mutants, and the teardown. Only the phases that ran are listed. A phase that ran more than once — a narrowing round, a schema batch — is summed and marked with its count. `Warm sandboxes` ends when the first of them is ready to take a mutant; the others finish building under `Incompatible mutants`. `Other` is what the phases do not account for. Discovery precedes `Total duration`, so it is listed but left out of `Other`.

```
Time by phase:
  Discovery                      0.6s
  Sandbox                        0.3s
  Schema build                  20.1s
  Schema narrowing              27.2s   4×
  Workers                        0.1s
  Baseline                       5.9s
  Mutants                      154.0s
  Stragglers                   211.0s
  Kills without activation       0.4s
  Warm sandboxes                25.0s
  Incompatible mutants         142.0s
  Teardown                       0.2s
  Other                          1.2s
```

The same table, with the start of every entry, is written to `<directory>/timing.json` whenever `--keep-logs` is set, with or without `--timing`. Use it to measure a change to the tool on one phase without the others' noise.

### Per-mutant logs

`--keep-logs <directory>` writes what each mutant's tests printed, one file per mutant, named after the mutant id. Without it that output is parsed into a verdict and discarded, which leaves an unexpected verdict with nothing behind it to read.

```
mutant:    swift-mutation-testing_42
location:  /Users/me/MyPackage/Sources/Validator.swift:18:9
operator:  RelationalOperatorReplacement
mutation:  > → >=
status:    Crash
activated: yes, the mutated code ran
duration:  2.25s
---
<everything the test run printed>
```

`activated` says whether the mutant's own code ran during that test run: `yes`, `no` (a passing suite is then reported as no coverage; a failing one is an [integrity warning](MUTATION-RESULTS.md#integrity-warnings)), or `not measured` when the mutant could not be instrumented (see [No coverage](MUTATION-RESULTS.md#no-coverage-)).

`Crash` is the verdict worth reaching for this first: it is reachable three separate ways — a fatal error, a bad instruction, or test output naming no failing test — and the verdict alone does not say which.

Mutants reported `Unviable` get a log too, holding the output of the build that failed — or a note that the mutation could not be applied. That is the verdict which explains itself least, and on some packages it is the majority of a run.

One file is written per mutant, so a large run produces as many logs as it has mutants, each holding a full test-suite run. Point it somewhere disposable.

### Progress output (default)

Streams build events and per-mutant results to stdout during execution.

```
  ✓ Discovery: 147 mutants (143 schematizable, 4 incompatible) in 2.3s

Building for testing...
  ✓ Built in 18.4s
  ✓ 3 simulators ready
    The clones' first boot keeps the machine busy for a few minutes; the first mutants take longer

Testing mutants...
  ✓ 1/147  ArithmeticOperatorReplacement  Calculator.swift:12
  ✗ 2/147  RelationalOperatorReplacement  Validator.swift:34
  ⚠ 3/147  RemoveSideEffects  Service.swift:55
  ⏱ 4/147  NegateConditional  Loop.swift:9
  – 5/147  SwapTernary  Formatter.swift:21
```

When the schema does not build, the run says which mutants it drops before rebuilding:

```
  ⚠ Schema did not build: retrying without 2 mutants, to be built one by one
```

If the unmutated suite fails against the schema build but passes against the unmutated project — a function with many mutants can grow too deep for a thread's stack in a debug build — the run says so instead of stopping. When a function body holds more than 16 mutants, the schema is built again in batches, each with at most 16 mutants of any body, and each batch is announced before its build:

```
  ⚠ The unmutated suite fails against the schema build but passes without it: testing its largest functions in batches

Schema batch 2 of 5 (at most 16 mutants per function):
```

Otherwise, or when a batch's build fails the suite too, those mutants are built one by one:

```
  ⚠ The unmutated suite fails against the schema build but passes without it: building its mutants one by one
```

The readiness line names simulators on a simulator destination and workers elsewhere (`✓ 4 workers ready`), and under simulators it says that their first boot keeps the machine busy, since the first mutants take longer while it lasts. A run whose every mutant has a verdict in the cache prints `✓ Loaded 147 mutants from cache` instead of building.

Those mutants are not lost: each gets a build of its own, like an incompatible mutant, which is slower. Their build errors are in the `--keep-logs` output.

When the schema still does not build, the run first builds an unmutated copy of the project, so that a project that does not build at all is not taken for mutants that do not compile. If that copy fails too, the run stops with exit code `1` and the build's output, and reports no score; `--keep-logs` keeps the output as `baseline.log`. Make the project build from the command line — `xcodebuild build-for-testing` with the same scheme and destination, or `swift build --build-tests` — before running again.

**Progress icons:**

| Icon | Meaning |
|---|---|
| `✓` | Killed — tests detected the mutation |
| `✗` | Survived — tests passed with the mutation active |
| `⚠` | Unviable — mutant did not compile |
| `⏱` | Timeout — test process exceeded the timeout |
| `–` | No coverage — the tests passed and none of them ran the mutated code |

### Text summary (always printed)

```
Results by file:
  Sources/Calculator.swift    score: 95.0%   killed: 19   survived: 1   timeout: 0   unviable: 0   no coverage: 0
  Sources/Validator.swift    score: 72.4%   killed: 21   survived: 8   timeout: 0   unviable: 0   no coverage: 0

Undetected mutants:
  Sources/Validator.swift:34:5   RelationalOperatorReplacement   survived
  Sources/Validator.swift:67:12   NegateConditional   survived

Overall mutation score: 85.3%
default tier: 94.1%
experimental tier (all operators): 85.3%
Detected: 122 (killed 122, timeout 0) / Undetected: 21 (survived 18, no coverage 3)
Killed: 122 / Survived: 18 / Timeouts: 0 / Unviable: 4 / NoCoverage: 3
Inconclusive: 1 (timeout: 0, activationUnknown: 1, notActivated: 0)
Activation not measured: 1 mutant
Total duration: 5m 12s
```

Between the survived mutants and the score, a run that killed or timed out mutants whose code never ran lists them under `Integrity warnings` — the first 10, then `and N more — see the JSON report`; see [Mutation Results](MUTATION-RESULTS.md#integrity-warnings). `Activation not measured` counts the mutants that could not be instrumented, such as a mutation in an enum raw value or an attribute argument: for them a passing suite is reported as survived rather than no coverage.

**Mutation score formula:**

```
detected   = killed + timeouts
undetected = survived + noCoverage
score      = detected / (detected + undetected) × 100
```

A mutant killed by a crash counts as killed. Unviable mutants are excluded from both numerator and denominator. The `Detected` line shows both sides of the fraction, so a score earned by timeouts is visible. This is the formula the Stryker schema applies, so the JSON report scores the same in any Stryker-compatible viewer — see [Mutation score](MUTATION-RESULTS.md#mutation-score).

When the run's operators span more than one [tier](#operator-tiers), one line per tier follows the overall score — `default tier: 94.1%`, then `experimental tier (all operators): 85.3%` — each the same formula over the mutants of the operators up to that tier, so the first is the number a `default` run would give and the last is the overall score. The HTML report shows them in a small table under the score, the Markdown summary as a list, and the JSON report as `config.scoreByTier`, a map from tier name to score (or `null` when the tier has no testable mutant). A run of one tier prints exactly what it printed before, and the JSON has no such field. `merge` recomputes the tier scores from the merged results, as it does the score. See [Score by tier](MUTATION-RESULTS.md#score-by-tier).

### Quiet mode (`--quiet`)

Suppresses all progress output. At the end the text summary, the `--timing` table when asked for, the lines naming each report written (`  ✓ JSON report: mutation-report.json`), the quality gate and the `  ✓ Baseline: <path>` line of `--write-baseline` are still printed, in that order. The lines of [`--diagnostics`](#xcode-diagnostics---diagnostics-xcode) are not progress and are printed all the same.

### Xcode diagnostics (`--diagnostics xcode`)

Xcode turns a line of the form `path:line:column: warning: message` printed by a Run Script phase into a clickable issue. `--diagnostics xcode` (or `diagnostics: xcode` in the file) prints one such line for each undetected mutant the moment its verdict is known, so a run started from a build phase fills the issue navigator while it goes, and a click opens the file and line of the mutant:

```
/Users/me/App/Sources/Calculator.swift:4:43: warning: Mutant survived [RelationalOperatorReplacement]: > → >=
/Users/me/App/Sources/Logic.swift:2:46: warning: Mutant not covered by any test [RelationalOperatorReplacement]: == → !=
```

- A survivor is `Mutant survived`, a mutant no test reaches is `Mutant not covered by any test`; killed, timed-out, crashed and unviable mutants print nothing. The operator is in brackets and the change is the mutant's description.
- The path is the project's own file, never the sandbox copy.
- Verdicts taken from the cache print the same lines, so a run that has nothing to build still lists its survivors.
- The lines go to standard output, between the progress lines, and `--quiet` keeps them. A message never holds a line break nor an `error:`, `warning:` or `note:` keyword, which Xcode would read as another diagnostic.
- Nothing else changes: the summary, the reports, the gate and the exit code are those of the same run without the option; a failing gate still exits with `2`, and Xcode then shows the build as failed.

[Running inside Xcode](#running-inside-xcode) has the steps to set up the Run Script phase, the traps on the way and what the warnings mean. The build settings a script phase exports as environment variables (`SDKROOT`, `BUILD_DIR`, `TOOLCHAINS`, …) are inherited by the `xcodebuild` the run starts, and do not change its verdicts: a run under the full environment of a phase gives the same results as one from a terminal. Other styles may follow; only `xcode` exists today.

### JSON report (`--output`)

Stryker-compatible JSON report written to the specified path: per-file source content, per-mutant status and reason, the fingerprint and activation of each mutant, score thresholds, and the plan the run executed. Field by field in [Stryker Compatibility](STRYKER-COMPATIBILITY.md). Each mutant that is inconclusive also has `inconclusiveReasons`. The [inconclusive verdicts](MUTATION-RESULTS.md#inconclusive-verdicts) summary and optional check appear under `config.trust`.

```bash
swift-mutation-testing --output mutation-report.json
```

### HTML report (`--html-output`)

A single self-contained HTML page: the score, the detection line and the totals, then a table per file with its score coloured (green at 100%, yellow from 50%, red below; `n/a` and uncoloured for a file with no mutant that could be tested) and its survived mutants — line, column, operator and change — in a collapsible list. Every path and mutation text is HTML-escaped.

```bash
swift-mutation-testing --html-output mutation-report.html
```

### SonarQube report (`--sonar-output`)

SonarQube Generic Issue Import Format. Survived mutants are reported as `MAJOR CODE_SMELL` issues; no-coverage mutants as `MINOR`. Each issue has the engine `swift-mutation-testing`, the operator as its rule, the message `[<operator>] <change>`, and a `filePath` relative to the project with no leading slash (`Sources/Foo.swift`), so run the scanner with the project root as its base directory.

```bash
swift-mutation-testing --sonar-output sonar.json
```

### SARIF report (`--sarif-output`)

[SARIF 2.1.0](https://docs.oasis-open.org/sarif/sarif/v2.1.0/sarif-v2.1.0.html), the format GitHub code scanning reads. Each undetected mutant is one result, so it appears as an annotation on the line in a pull request and as an alert in the repository's Security tab.

- Only survived and no-coverage mutants are results, both at level `warning` — code scanning has no higher level for a quality finding, and `note` is hidden by default.
- There is one rule per operator present, with a description and a link to the [operator reference](#operator-identifiers). The message says whether a test ran the code (`No test failed when this code was changed.`) or none did (`No test executed this code.`), and `properties.mutationStatus` is `survived` or `noCoverage`.
- Locations are relative to the project, under the `%SRCROOT%` base, and columns are counted in UTF-16 code units, as SARIF expects.
- Each result carries the mutant's fingerprint as a partial fingerprint (`swiftMutationTesting/v1`), so code scanning keeps tracking the same alert across commits and closes it once the mutant is killed.
- Code scanning accepts at most 25,000 results per upload. Beyond that, the first 25,000 by file and line are written and a warning is printed.

```bash
swift-mutation-testing --sarif-output mutation-report.sarif
```

Upload it with `github/codeql-action/upload-sarif`, as in [the workflow below](#github-actions--annotations-job-summary-and-quality-gate).

### Markdown summary (`--markdown-output`)

A short summary for places that render Markdown, such as a GitHub Actions job summary or a GitLab merge request note: the score, the detection line and the totals, the quality gate's checks when a gate is configured, a table per file, and the first 20 undetected mutants.

```bash
swift-mutation-testing --markdown-output mutation-summary.md
cat mutation-summary.md >> "$GITHUB_STEP_SUMMARY"
```

### Caching

Results are cached at `<project>/.swift-mutation-testing-cache/results.json`, keyed by SHA256 of the source and test file contents, together with whether the mutated code ran and how long its tests took. `metadata.json` next to it holds the hashes of the test files and sources the cache was made against, the tests it was made with, and the [coverage map](#which-tests-a-mutant-runs). On subsequent runs, cached mutants skip the build and test cycle entirely. A timeout is not a cached verdict — the mutant runs again next time — but its duration is kept, so the next run starts it before the mutants with a shorter one (see [Parallelism](#parallelism)).

The cache format is versioned. A cache written by an older version is discarded once, with a warning, and the run tests every mutant again; the next run writes a cache in the current format.

The cache does not record how many workers ran. A kill from a test that tripped over a copy of itself in another worker (see [Parallelism](#parallelism)) is cached like any other and replayed by a later run with `--concurrency 1`. `--no-cache` neither reads nor writes the cache, so it does not clear it either: delete `.swift-mutation-testing-cache` to have those mutants tested again.

A cache belongs to the tests it was made with: the scheme, destination, project or workspace and `--xcodebuild-arg` arguments for Xcode, `--target` and `--testing-framework`. A run with any of them changed discards the cache, with a note, and tests every mutant again. To keep verdicts for two targets, give each its own CI job and cache. When some verdicts come from the cache, the summary says how many:

```
Verdicts from cache: 212 of 278
```

```
  ✓ Loaded 147 mutants from cache
```

Use `--no-cache` to force a full re-run:

```bash
swift-mutation-testing --no-cache
```

Besides `results.json`, written when a run ends, the cache keeps a journal, `journal.jsonl`, with every verdict appended the moment it is known. A run that is interrupted leaves its verdicts there, and the next run continues from them; see [Resuming an interrupted run](#resuming-an-interrupted-run).

---

## Suppressing Mutations

Two comment directives keep code out of the run. They are comments, so they need nothing declared and never affect your build.

```swift
// swift-mutation-testing:disable
func legacyParser(_ input: String) -> Result {
    // No mutant anywhere in this function
}

// swift-mutation-testing:disable — generated from the schema
struct GeneratedModel {
    // No mutant anywhere in this type
}

func checksum(_ data: Data) -> UInt32 {
    // swift-mutation-testing:disable-next-line
    var hash: UInt32 = 0x811c9dc5   // no mutant on this line
    ...
}
```

- `// swift-mutation-testing:disable`, in the comments right above a declaration, suppresses the whole declaration: functions, initializers, `deinit`, subscripts, classes, structs, enums, actors, extensions and properties. Attributes and doc comments may sit between it and the declaration.
- `// swift-mutation-testing:disable-next-line`, on a line of its own or at the end of one, suppresses every mutant on the line that follows.
- Anything after the directive, separated by a space, is a free-form reason. A comment that does not start with the exact directive — `disabled`, a `/* … */` block, the directive in the middle of a sentence — does nothing.

Suppressed mutations never appear in the report — they are filtered out before execution.

### Suppressing one operator

Either directive may name the operators it applies to. The other operators keep mutating the declaration or the line, so a function that only trips one operator keeps its signal for the rest:

```swift
// swift-mutation-testing:disable RemoveSideEffects — the calls are logging
func track(_ event: Event) {
    logger.log(event)                 // no RemoveSideEffects mutant here
    if event.isCritical { alert() }   // NegateConditional still mutates the condition
}

func clamp(_ value: Int) -> Int {
    // swift-mutation-testing:disable-next-line RelationalOperatorReplacement, NegateConditional
    if value > 100 { return 100 }     // no relational or negation mutant on this line
    return value
}
```

```
// swift-mutation-testing:disable[-next-line] [Operator[, Operator…]] [reason]
```

- The names follow the directive, separated by commas, spaces or both: `A, B`, `A B` and `A,B` are the same list. They are the identifiers of the [operators](#operator-identifiers), written exactly as `--operator` takes them, case included: `RelationalOperatorReplacement`, `BooleanLiteralReplacement`, `LogicalOperatorReplacement`, `ArithmeticOperatorReplacement`, `NegateConditional`, `SwapTernary`, `RemoveSideEffects`.
- The list ends at the first word that is not an operator identifier; that word and the rest of the comment are the reason. A colon right after a name ends the list too: `disable RemoveSideEffects: reason` names one operator.
- A directive with no name, or whose first word is not an identifier, applies to every operator, as before: `// swift-mutation-testing:disable flaky under load` suppresses everything.
- Two directives over the same code add up: `disable NegateConditional` on a function and `disable-next-line SwapTernary` inside it suppress both operators on that line.
- A first word that is capitalised and within two edits of an identifier — `SwapTernery`, `NegateConditionl` — is most likely a typo. The directive still applies to every operator, and the run prints one warning, the first time only:

```
Warning: unknown operator 'SwapTernery' in a suppression directive; did you mean 'SwapTernary'?
```

Before 1.9.0 every word after the directive was part of the reason. A comment whose reason happened to start with an operator identifier — `// swift-mutation-testing:disable NegateConditional causes a loop` — now applies to that operator only, and the mutants of the other operators come back. Start the reason with another word — `// swift-mutation-testing:disable all: NegateConditional causes a loop` — to keep the old meaning.

Earlier versions documented a `@SwiftMutationTestingDisabled` attribute. Swift rejects an attribute nothing declares, so it broke the build of any project that used it; the tool still honours it for projects that declared it themselves, but the comments are the way to suppress.

For whole files or directories — generated or vendored code — use `--exclude` instead.

### Excluding files

`--exclude` (repeatable) and the `exclude` key take two kinds of pattern:

- **A glob** — any pattern with `*`, `?` or `[` — is matched against the file's path relative to the project root, and also against the absolute path. `*` and `**` both cross directories:

  | Pattern | Leaves out |
  |---|---|
  | `**/Generated/**` | every file under any `Generated` directory, the root's included |
  | `Sources/Generated/**` | every file under `Sources/Generated` |
  | `*.pb.swift` | every file ending in `.pb.swift` |
  | `Sources/[AB]*/**` | every file under a `Sources` directory starting with `A` or `B` |

- **A fragment** — a pattern without those characters — leaves out every file whose path contains it: `/Generated/` leaves out any file under a `Generated` directory. Fragments are how `--exclude` always matched, so existing configurations keep working.

### Including files

`--include` (repeatable) and the `include` key do the opposite: with at least one pattern, only the files that match one of them are mutated. The patterns are the same two kinds as `--exclude`, a glob or a fragment of the path, and a file's own path relative to the project is the simplest of them:

```bash
swift-mutation-testing --include Sources/App/Billing/Invoice.swift --include "Sources/App/Payments/**"
```

- The exclusions always win: a file that matches an `include` and an `exclude`, or one the tool never mutates (`/Tests/`, `Package.swift`, …), stays out.
- With `--sources-path`, the inclusion applies inside the chosen root.
- A pattern that matches no file prints `Warning: --include '<pattern>' matched no files`. When nothing remains, the run ends as it does for a project with no mutant, with exit code `1` and no score.
- The mutants of an included file are the ones a full run finds in it: same fingerprints, same positions, same verdicts. Only the set of files changes.
- The list is part of the run's scope: a plan records it, `run --plan` and `merge` use the plan's, and a baseline written with another list is refused. A run over a few files is not comparable to a baseline of the whole project — its "fixed" mutants and score drop would count files it never saw — so a gate per pull request records and uses a baseline made with the same `include`.

In CI the list usually comes from the files a pull request changed, built in the shell:

```bash
git diff --name-only origin/main...HEAD -- '*.swift' \
  | sed 's/^/--include /' \
  | xargs swift-mutation-testing --quiet
```

A file name with a space breaks that pipeline; quote each path, or pass the flags by hand. Deleted files produce a warning and nothing else.

### Excluding calls

`RemoveSideEffects` removes a standalone call statement, and a logging or metrics call almost never has a test that notices. `--exclude-call <name>` (repeatable) and the `exclude-calls` key name the calls the operator leaves alone, so the rest of the function keeps its mutants:

```yaml
exclude-calls:
  - log
  - Analytics.track
```

- A **function name** — no dot — matches a call to that function on anything: `log` matches `log(...)`, `logger.log(...)` and `self.log(...)`. It does not match `catalog(...)` or `logger.logAll(...)`.
- A **dotted callee** matches the call whose callee ends with those components: `Logger.log` matches `Logger.log(...)` and `App.Logger.log(...)`, not `Analytics.log(...)`.
- The match is on the text of the call as written, not on the function the compiler resolves. The built-in list — `print`, `debugPrint`, `assert`, `assertionFailure`, `precondition`, `preconditionFailure`, `fatalError`, `super.init`, `self.init` — stays in force; the names add to it.
- The list is part of the run's scope: a plan records it, `run --plan` and `merge` use the plan's, and a baseline written with another list is refused the way a different `exclude` is.

Without the option, discovery is exactly what it was. The option affects no other operator; to keep a whole declaration or line out of the run, use the [suppression comments](#suppressing-mutations).

Some code is never mutated without any pattern or annotation:

- test code — any path containing `/Tests/`, `/Mocks/`, `/Stubs/`, `/Fakes/`, `/TestHelpers/`, `/TestSupport/`, `Tests.swift`, `Mock.swift` or `Spec.swift`;
- package manifests (`Package.swift`, `Package@swift-*.swift`) and `Snippets/`;
- build output and the tool's own directories: `.build/`, `DerivedData/`, `.swift-mutation-testing-derived-data/`, `.swift-mutation-testing-cache/`;
- the branches of an `#if` the macOS build leaves out — `#if os(Windows)`, `#if os(Linux)`, `#if canImport(Glibc)`, the `#else` of `#if canImport(Darwin)`.

A mutant in such a branch compiles to nothing and no test could reach it, so it would only inflate the survivor count. An `#if` on a module the tool does not know is kept whole.

---

## Quality Gate

By default a completed run exits with `0` whatever the score. The quality gate turns the result into a pass or fail for CI, and exits with `2` when it fails, after every report has been written.

| Policy | Flag / key | Fails when |
|---|---|---|
| Minimum score | `--min-score` / `min-score` | the score is below the minimum |
| Maximum drop | `--max-score-drop` / `max-score-drop` | the score is more than N points below the baseline's |
| No new survivors | `--max-new-survivors` / `max-new-survivors` | more than N undetected mutants (survived or no coverage) are not in the baseline |
| Integrity warnings | `--max-integrity-warnings` / `max-integrity-warnings` | more than N mutants were killed or timed out without the mutated code running |
| Inconclusive mutants | `--max-inconclusive` / `max-inconclusive` | more than N mutants timed out or were killed without confirmed activation |

Any combination can be set, on the command line or in `.swift-mutation-testing.yml`; the command line wins. Timeouts count as detected, as they do in the score.

The score the gate compares is the run's overall score, over every operator that ran, whatever the [tiers](#operator-tiers) present. A run with `--operator-tier experimental` scores lower than a `default` run of the same project, since the experimental operators leave more survivors: choose `--min-score` for the tier you run, and keep the tier the same between a baseline and the runs measured against it.

An integrity warning is a verdict the test suite gave for a reason other than the mutation: a flaky or broken test, or a fault in the environment. See [Integrity warnings](MUTATION-RESULTS.md#integrity-warnings). Unset, they are listed and never fail the run; `--max-integrity-warnings 0` makes CI fail on the first one, so a flaky suite cannot keep inflating the score. This policy needs no baseline.

Use `--max-inconclusive 0` to fail on any final timeout or any kill (including a crash) with missing or negative activation evidence. The [reasons](MUTATION-RESULTS.md#inconclusive-verdicts) can overlap. Each mutant counts once. The limit needs no baseline. Without a limit the gate skips this check, and a run with no inconclusive mutant reports as before. The flag without a value, or the flag or key with a negative number or a value that cannot be parsed as an integer, stops the command with exit code `1` before execution. `activationUnknown` also covers mutants whose code cannot take the activation call, so a limit of zero can fail with no weak test behind it; see [Inconclusive verdicts](MUTATION-RESULTS.md#inconclusive-verdicts).

```bash
swift-mutation-testing run . --min-score 80 --max-inconclusive 0 --output result.json
swift-mutation-testing merge part-1.json part-2.json --plan plan.json --max-inconclusive 1
```

For a sharded run, apply the limit to the complete merge. Two shards with one timeout each fit a limit of one individually. Their merge fails with two. A count limit alone allows an all-unviable run, so add `--min-score 0` or a higher floor to require a score.

```
Quality gate: FAILED
  ✓ score 90.4% ≥ 85.0%
  ✓ score drop 0.7 pts ≤ 2.0 pts
  ✗ 2 new undetected mutants (max 0)
      Sources/Parser.swift:88   RelationalOperatorReplacement   < → <=
      Sources/Cache.swift:12   RemoveSideEffects   remove store()
  ℹ 3 mutants detected now that were undetected in the baseline
```

The checks come in the order of the table above, and at most 20 new undetected mutants are listed. The Markdown summary lists them too.

A run in which no mutant could be tested — every one unviable — has no score, and the score checks fail on it rather than pass: `--min-score` prints `no score, since no mutant could be tested`, `--max-score-drop` prints `no score to compare with the baseline's`. A baseline written by such a run records no score, and a later run measured against it counts as no drop.

### Baselines

`--max-new-survivors 0` is what lets a project with existing survivors adopt the gate: the survivors already reviewed are recorded in a baseline, and CI fails on the first new one.

```bash
# Record the current state once, and commit the file
swift-mutation-testing --write-baseline .swift-mutation-testing-baseline.json

# In CI: fail on any survivor that is not in the baseline
swift-mutation-testing --baseline .swift-mutation-testing-baseline.json --max-new-survivors 0
```

Passing `--baseline` and `--write-baseline` together compares against the old baseline and then writes the new one, whatever the gate's outcome. Both paths are relative to the project.

The baseline is a JSON file meant to be committed and reviewed: the score, the scope of the run, and one entry per undetected mutant with its file, line, operator and change, sorted so its diff reads well in a pull request.

Mutants are matched by a **fingerprint**, not by position: a hash of the file path relative to the project, the declaration that contains the mutant (such as `Parser.parse(_:)`), the operator, the change, and the statement the mutant sits in, taken without its nested blocks, comments and spacing. Adding lines above a mutant, editing another function, editing or adding other statements of the same function, reformatting the statement or editing the body of its `if`, and cloning the project to another directory all leave its fingerprint unchanged. Renaming the function or the file, or editing the statement itself, gives the mutant a new fingerprint, and it is reviewed as new.

A baseline written by 1.8.1 or earlier has `formatVersion` 1 and fingerprints of an older scheme. It still reads: that run matches its entries to the current mutants by file, line, operator and change instead, says so (`ℹ Baseline … has format version 1: its mutants are matched by file, line and change this once`), and `--write-baseline` writes the new format. Write it again once; a mutant whose line moved since the old baseline was written is reported as new on that one run.

A baseline records the scope it was made with — operators, `sources-path`, `exclude` patterns, `include` patterns and `exclude-calls`. When the current run's scope differs, the run stops with exit code `1` before any mutant runs, because comparing different scopes would report survivors that are merely out of scope as new, or hide real ones. A baseline written by a newer, incompatible version is refused the same way.

The fingerprint is also written to each mutant in the JSON report (`--output`).

---

## CI/CD Integration

An AI coding agent can run the tool and act on its report with the [Claude Code plugin](../README.md#using-with-ai-coding-agents), whose skill covers the same flow as this section.

### GitHub Actions — annotations, job summary and quality gate

A complete workflow: each undetected mutant becomes an annotation on its line in the pull request (SARIF through code scanning), the summary goes to the job summary, the reports are kept as an artifact, and a failed quality gate fails the job — after everything has been published.

```yaml
name: Mutation testing

on: pull_request

permissions:
  contents: read
  security-events: write   # needed to upload the SARIF report

jobs:
  mutation-testing:
    runs-on: macos-15
    steps:
      - uses: actions/checkout@v6

      - name: Install swift-mutation-testing
        run: |
          brew tap ericodx/homebrew-tools
          brew install swift-mutation-testing

      - name: Restore the result cache
        uses: actions/cache@v5
        with:
          path: .swift-mutation-testing-cache
          key: mutation-cache-${{ github.ref_name }}-${{ hashFiles('**/*.swift') }}
          restore-keys: mutation-cache-

      - name: Mutation testing
        id: mutation
        run: |
          set +e
          swift-mutation-testing --quiet \
            --sarif-output mutation-report.sarif \
            --markdown-output mutation-summary.md \
            --html-output mutation-report.html \
            --baseline .swift-mutation-testing-baseline.json --max-new-survivors 0
          echo "exit-code=$?" >> "$GITHUB_OUTPUT"

      - name: Annotate the pull request
        if: always() && hashFiles('mutation-report.sarif') != ''
        uses: github/codeql-action/upload-sarif@v4
        with:
          sarif_file: mutation-report.sarif
          category: swift-mutation-testing

      - name: Write the job summary
        if: always() && hashFiles('mutation-summary.md') != ''
        run: cat mutation-summary.md >> "$GITHUB_STEP_SUMMARY"

      - name: Keep the HTML report
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: mutation-report
          path: mutation-report.html
          if-no-files-found: ignore

      - name: Fail on errors and on a failed quality gate
        env:
          EXIT_CODE: ${{ steps.mutation.outputs.exit-code }}
        run: exit "$EXIT_CODE"
```

The mutation testing step records the exit code instead of failing, so the steps after it publish the reports first; the last step then fails the job with that code — `2` for a failed quality gate, `1` for an error.

- It needs a macOS runner.
- Uploading SARIF needs `security-events: write`. Pull requests from forks get a read-only token, so skip the upload step there.
- Drop the `--baseline` flags, or use `--min-score`, if the project has no baseline yet — see [Quality Gate](#quality-gate).

The shorter recipes below cover one piece each.

### GitHub Actions — a package on a Linux runner

A package needs no macOS runner. On `ubuntu-latest` install the static Linux binary of a release next to a Swift toolchain — the `swift:6.2` container image brings one — and run the same command; the reports and the quality gate are the same as on macOS:

```yaml
jobs:
  mutation-testing:
    runs-on: ubuntu-latest
    container:
      image: swift:6.2
      options: --init
    steps:
      - uses: actions/checkout@v6

      - name: Install swift-mutation-testing
        env:
          VERSION: "1.9.0"
        run: |
          curl -L "https://github.com/ericodx/swift-mutation-testing/releases/download/v${VERSION}/swift-mutation-testing-v${VERSION}-linux-$(uname -m).tar.gz" \
            | tar -xz
          mv swift-mutation-testing /usr/local/bin/

      - name: Mutation testing
        run: swift-mutation-testing --quiet --markdown-output mutation-summary.md

      - name: Write the job summary
        if: always() && hashFiles('mutation-summary.md') != ''
        run: cat mutation-summary.md >> "$GITHUB_STEP_SUMMARY"
```

`--init` gives the container an init process that reaps the processes a timed-out mutant leaves behind. The `swift:6.2` image has `curl`; a plain Ubuntu runner needs a Swift toolchain installed first (for instance with [swiftly](https://www.swift.org/install/linux/)).

### GitHub Actions — run on every push

```yaml
- name: Mutation testing
  run: |
    swift-mutation-testing ${{ github.workspace }} \
      --scheme MyApp \
      --destination "platform=macOS" \
      --quiet
```

### GitHub Actions — generate HTML report as artifact

```yaml
- name: Mutation testing
  run: |
    swift-mutation-testing ${{ github.workspace }} \
      --scheme MyApp \
      --destination "platform=macOS" \
      --html-output mutation-report.html \
      --quiet

- name: Upload mutation report
  uses: actions/upload-artifact@v4
  with:
    name: mutation-report
    path: mutation-report.html
```

### GitHub Actions — SonarQube integration

```yaml
- name: Mutation testing
  run: |
    swift-mutation-testing ${{ github.workspace }} \
      --scheme MyApp \
      --destination "platform=macOS" \
      --sonar-output sonar.json \
      --quiet

- name: SonarQube scan
  uses: SonarSource/sonarqube-scan-action@v7
  env:
    SONAR_TOKEN: ${{ secrets.SONAR_TOKEN }}
  with:
    args: >
      -Dsonar.externalIssuesReportPaths=sonar.json
```

### GitHub Actions — with config file

```yaml
- name: Mutation testing
  run: swift-mutation-testing ${{ github.workspace }} --quiet
```

When `.swift-mutation-testing.yml` is committed to the repository, no additional flags are needed.

### GitHub Actions — quality gate with a baseline

```yaml
- name: Mutation testing
  run: |
    swift-mutation-testing ${{ github.workspace }} \
      --baseline .swift-mutation-testing-baseline.json \
      --max-new-survivors 0 \
      --min-score 80 \
      --output mutation-report.json \
      --quiet
```

The step fails with exit code `2` when the gate fails. To accept the current survivors, run with `--write-baseline .swift-mutation-testing-baseline.json` locally and commit the file.

### Speed up CI with caching

Cache the `.swift-mutation-testing-cache` directory between runs to avoid re-testing unchanged mutants.

```yaml
- name: Cache mutation results
  uses: actions/cache@v4
  with:
    path: .swift-mutation-testing-cache
    key: mutation-cache-${{ hashFiles('Sources/**/*.swift', 'Tests/**/*.swift') }}
    restore-keys: mutation-cache-

- name: Mutation testing
  run: swift-mutation-testing ${{ github.workspace }} --quiet
```

### Limit scope in CI

Run only a subset of operators to keep CI fast, and run the deep set locally with `--operator-tier experimental`:

```yaml
- name: Mutation testing (fast)
  run: |
    swift-mutation-testing ${{ github.workspace }} \
      --operator NegateConditional \
      --operator SwapTernary \
      --quiet
```

Or mutate only the files the pull request changed, with [`--include`](#including-files) built from `git diff`; a full checkout (`fetch-depth: 0`) is needed for the base branch to exist:

```yaml
- name: Mutation testing (changed files)
  run: |
    git diff --name-only origin/${{ github.base_ref }}...HEAD -- '*.swift' \
      | sed 's/^/--include /' \
      | xargs swift-mutation-testing ${{ github.workspace }} --quiet
```

---

## Exit Codes

A run that finds no mutant at all — a `--sources-path` with nothing mutable, everything excluded, no operator that applies — ends with `1` and says so. It reports no score: a 100% over zero mutants would be a perfect result for code that was never measured. So does a run whose unmutated project does not build: it ends with `1` and the build's output, before any mutant is tested. And so does one whose unmutated suite fails, crashes or does not finish within `--timeout`, on an Xcode project as on a package: every mutant would be reported killed by a failure that is already there, so the run names the failing tests instead, and `--keep-logs` keeps the suite's output as `baseline.log`. A shard of a plan is the exception: splitting by file can leave one empty, and `merge` accounts for every mutant anyway.

| Code | Meaning |
|---|---|
| `0` | Success — the run completed, and the quality gate passed if one was configured |
| `1` | Error — usage error, build failure, unreadable or out-of-scope baseline, no mutant found in scope, or unexpected failure |
| `2` | Quality gate failed — the reports were written, but the result did not meet the policy |

Use the exit code in shell scripts:

```bash
swift-mutation-testing --quiet --min-score 80
case $? in
  0) echo "Mutation testing completed" ;;
  1) echo "Error — check scheme, destination, and project path" ; exit 1 ;;
  2) echo "Quality gate failed" ; exit 2 ;;
esac
```
