# Swift Mutation Testing

[![Swift Package Index](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fericodx%2Fswift-mutation-testing%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/ericodx/swift-mutation-testing)
[![Swift Package Index](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fericodx%2Fswift-mutation-testing%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/ericodx/swift-mutation-testing)
[![CI](https://img.shields.io/github/actions/workflow/status/ericodx/swift-mutation-testing/main-analysis.yml?branch=main&style=flat-square&logo=github&logoColor=white&label=CI&color=4CAF50)](https://github.com/ericodx/swift-mutation-testing/actions)
[![Quality Gate Status](https://sonarcloud.io/api/project_badges/measure?project=ericodx-swift-mutation-testing&metric=alert_status)](https://sonarcloud.io/summary/new_code?id=ericodx-swift-mutation-testing)
[![Coverage](https://sonarcloud.io/api/project_badges/measure?project=ericodx-swift-mutation-testing&metric=coverage)](https://sonarcloud.io/summary/new_code?id=ericodx-swift-mutation-testing)
[![Mutation score](https://img.shields.io/badge/mutation%20score%20(default%20tier)-98.3%25-lightgray?logo=jest&logoColor=white)](https://github.com/ericodx/swift-mutation-testing/blob/main/Docs/MUTATION-RESULTS.md)
[![XERJ Corpus Hub contributor](https://hub.xerj.org/contributors/ericodx/badge.svg)](https://hub.xerj.org/contributors/ericodx)

**Measure and improve test effectiveness in Swift codebases using mutation testing.**

`swift-mutation-testing` is a CLI for mutation testing of Swift projects — both Xcode and Swift Package Manager, on macOS, and Swift packages on Linux. It modifies your source code in small, targeted ways — mutations — and runs your test suite against each one. A mutation that goes undetected reveals missing tests or weak assertions. The result is a mutation score that reflects how effectively your tests catch real bugs.

## Why

Traditional test coverage does not guarantee that tests catch real bugs.

Mutation testing introduces controlled changes to your code to verify that your tests fail when behavior changes. Surviving mutations indicate gaps in test effectiveness.

## Features

- Mutation testing for Xcode projects and workspaces and for SPM packages — every project and module of a workspace in one build; SPM packages also on Linux, from a static binary
- Supports both XCTest and Swift Testing frameworks
- 11 mutation operators (relational, boolean, logical, arithmetic, negate conditional, swap ternary, remove side effects, swap range, remove void function body, compound assignment, swap switch cases), in tiers measured on real packages — `--operator-tier` picks how deep a run goes, see [Operators](Docs/OPERATORS.md)
- Schematization — builds once, tests all mutants via runtime switch; a coverage map from the unmutated run gives each mutant only the tests that reach its code, and reports a mutant no test reaches as no coverage without running it
- Activation verification — every verdict records whether the mutated code actually ran; a passing suite that never reached it is reported as no coverage, and a mutant missing from the build stops the run
- Parallel test execution with configurable concurrency
- Built sandboxes kept between runs in `$TMPDIR/swift-mutation-testing`, so the next run builds incrementally (`--no-warm-sandbox` builds from scratch)
- `--timing` shows how a run's time splits between its phases
- Runs inside Xcode: a Run Script phase of an aggregate target with `--diagnostics xcode` lists every undetected mutant in the issue navigator as its verdict arrives, a click away from its line ([how to set it up](Docs/USAGE.MD#running-inside-xcode))
- SHA256-based result caching across runs, with a journal that lets an interrupted run continue where it stopped
- Plans: `plan` writes what a run will do, `run --plan --shard i/n` executes a slice of it on any machine, `merge` joins the slices into one report, `reproduce` reruns one mutant with its sandbox kept
- Multiple report formats: text, JSON (Stryker-compatible), HTML, SonarQube, SARIF (GitHub code scanning), Markdown
- Pull request annotations through GitHub code scanning, and a job summary, from the SARIF and Markdown reports
- Simulator pool for simulator destinations: one clone of the destination's simulator per worker, cloned and booted while the schema builds
- Scope by file — `--include` mutates only the files a pattern matches, so a CI job can test the files a pull request changed
- Mutation suppression by comment — `// swift-mutation-testing:disable` on a declaration, `// swift-mutation-testing:disable-next-line` on a line, for every operator or only for the ones named (`// swift-mutation-testing:disable RemoveSideEffects`)
- Quality gate for CI: minimum score, maximum drop, no new survivors against a committed baseline, a limit on integrity warnings, and a limit on inconclusive verdicts
- Configurable via YAML or CLI flags
- CI/CD ready with caching support

## Install

```bash
brew tap ericodx/homebrew-tools
brew install swift-mutation-testing
```

Other installation methods — mise, pre-built binary, build from source — are covered in the [Installation Guide](Docs/INSTALLATION.MD). Every release ships a macOS (Apple silicon) binary and static Linux binaries for x86_64 and aarch64; Linux runs SwiftPM packages, Xcode projects need macOS.

## Quick start

```bash
# Generate a config file (auto-detects project type, workspace or project, scheme, destination, test target and testing framework)
swift-mutation-testing init

# Run mutation testing
swift-mutation-testing

# Run on an SPM package (no scheme or destination needed)
swift-mutation-testing /path/to/my-package

# List the operators with their tier, or describe one
swift-mutation-testing operators
swift-mutation-testing operators SwapTernary
```

Example output:

```
  ✓ Discovery: 147 mutants (143 schematizable, 4 incompatible) in 2.3s

Building for testing...
  ✓ Built in 18.4s
  ✓ 3 simulators ready
    The clones' first boot keeps the machine busy for a few minutes; the first mutants take longer

Testing mutants...
  ✓ 1/147  LogicalOperatorReplacement  Validator.swift:18
  ✗ 2/147  NegateConditional  Validator.swift:34
  ✓ 3/147  SwapTernary  FeatureFlags.swift:9

Results by file:
  Sources/Validator.swift    score: 72.4%   killed: 21   survived: 8   timeout: 0   unviable: 0   no coverage: 0
  Sources/FeatureFlags.swift    score: 100.0%   killed: 6   survived: 0   timeout: 0   unviable: 0   no coverage: 0

Undetected mutants:
  Sources/Validator.swift:34:5   NegateConditional   survived

Overall mutation score: 85.3%
Detected: 122 (killed 122, timeout 0) / Undetected: 21 (survived 21, no coverage 0)
Killed: 122 / Survived: 21 / Timeouts: 0 / Unviable: 4 / NoCoverage: 0
Total duration: 5m 12s
```

## Configuration

Drop a `.swift-mutation-testing.yml` in the project root:

**Xcode project:**

```yaml
scheme: MyApp
destination: platform=iOS Simulator,name=iPhone 16
# test-target: MyAppTests
# timeout: 120
# concurrency: 4
```

**SPM package** (scheme and destination are not needed):

```yaml
# test-target: MyPackageTests
# timeout: 30
# concurrency: 4
```

**Mutation operators** (both project types). A run takes the operators of the `default` tier — `LogicalOperatorReplacement`, `NegateConditional` and `SwapTernary`; `operator-tier: experimental` runs all eleven. `active: false` leaves an operator out; `active: true` adds nothing the tier does not already run:

```yaml
# operator-tier: experimental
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

Full reference in the [Usage & Configuration Guide](Docs/USAGE.MD).

## Using with AI coding agents

The repository is a [Claude Code](https://code.claude.com) plugin marketplace. Its plugin ships a skill that teaches Claude when to run mutation testing, how to read the report, and how to write the test that kills a surviving mutant:

```bash
claude plugin marketplace add ericodx/swift-mutation-testing
claude plugin install swift-mutation-testing@swift-mutation-testing
```

Then ask Claude, in a Swift project, something like *"how good are the tests in this package?"*. The skill is in [`skills/swift-mutation-testing/SKILL.md`](skills/swift-mutation-testing/SKILL.md) and needs the CLI [installed](#install). Updating, project-wide installs and uninstalling are covered in the [Installation Guide](Docs/INSTALLATION.MD#claude-code-plugin-ai-coding-agents).

## Documentation

| Document | Description |
|---|---|
| [Building](Docs/BUILDING.md) | Contributor build, test, fixture, and local hook workflow |
| [Installation](Docs/INSTALLATION.MD) | Homebrew, mise, pre-built binary, build from source, Claude Code plugin |
| [Usage & Configuration](Docs/USAGE.MD) | CLI options, YAML config, output formats, CI integration |
| [Mutation Results](Docs/MUTATION-RESULTS.md) | What each result means and when it occurs; schematizable vs incompatible mutants |
| [Operators](Docs/OPERATORS.md) | Every operator's tier, the campaign that measured it, and how to reproduce the numbers |
| [Architecture](Docs/Architecture/README.md) | Pipeline design, module map, schematization, execution model |
| [Codebase Reference](Docs/CodeBase/README.md) | Every type, protocol, and stage documented |
| [Stryker Compatibility](Docs/STRYKER-COMPATIBILITY.md) | JSON report format compatibility with the Stryker schema |
