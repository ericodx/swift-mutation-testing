# Building for Contributors

This guide is for contributors who need to build, test, and smoke-test
`swift-mutation-testing` from a local checkout. Installation options for users
are covered in [Installation](INSTALLATION.MD).

## Prerequisites

- macOS 15 or later with Xcode 26 or later, or Linux with a Swift toolchain
  (see [Linux](#linux) for what runs there)
- Swift 6.2 or later (`Package.swift` declares `swift-tools-version: 6.2`)
- Git
- pre-commit, for local repository hooks

Verify the Swift toolchain before running package commands:

```bash
swift --version
```

## Build and Test

Run a debug build for day-to-day development:

```bash
swift build
```

Run the test suite:

```bash
swift test --no-parallel
```

Always `--no-parallel`, which is what CI does. Several tests capture stdout or
drive real processes, and two of them running at once read each other's
output.

`swift test --enable-code-coverage --no-parallel` also writes a coverage
profile. On every push to `main`, CI turns that profile into the report
SonarCloud reads. Region coverage is the number that matters here: the
commands that print it from the profile, and the regions the suite
deliberately leaves uncovered with a reason each, are in
[Docs/CodeBase/README.md](CodeBase/README.md#regions-the-suite-deliberately-does-not-cover).
Anything uncovered that is not on that list is a gap.

The `Makefile` wraps the same commands: `make test` runs the suite,
`make coverage` writes `coverage/code-coverage-report.xml` the way CI does,
`make regions` prints the region coverage of every file under `Sources/` from
the profile `make coverage` left, and `make sonar` publishes it (it needs
`sonar-scanner` and `SWIFT_MUTATION_TESTING_SONAR_TOKEN`).

On a pull request, CI also runs
`swift .github/scripts/operator-campaign/campaign.swift check`, which
aggregates the fixture in `.github/scripts/operator-campaign/check/` and
compares it with its expected output. Run it after changing the campaign
script.

The suite includes unit tests and fixture-backed integration coverage. If the
toolchain is older than the version required by `Package.swift`, upgrade Swift
before trusting the result.

## Linux

The package builds and its whole test suite passes on Linux (Ubuntu 24.04,
Swift 6.3), and a SwiftPM package can be mutation-tested there: the run
builds the tests with `swift build --build-tests`, lists the XCTest tests of
the one executable test product SwiftPM builds there with `-l`, collects the
same per-mutant coverage map as on macOS and runs each mutant's reaching tests
through that product, reading the result shapes Linux prints. `--scheme`,
`--destination`, `--workspace`, `--project` and a detected Xcode project stop
with `Xcode projects are only supported on macOS`.

Everything Apple-only lives in `Sources/SwiftMutationTesting/Platform/` and
behind `#if canImport(Darwin)` / `#if canImport(IOKit)`: the process table
comes from `sysctl` on macOS and `/proc` on Linux, SHA-256 is the package's
own, the sleep assertion is a no-op off macOS. Tests that need Xcode, the
simulator or a running `xcodebuild` carry the `.macOSOnly` trait and are
skipped, not failed, on Linux, each as a `➜ Test "…" skipped: "requires macOS"`
line of the test output; tests that need Linux carry `.linuxOnly` and are
skipped the same way on macOS.

Every pull request builds and tests the package on Linux as well
(`validate-and-test-linux` in `pull-request-analysis.yml`): `ubuntu-latest`
(x86_64) and `ubuntu-24.04-arm` (aarch64), in the `swift:6.2` container that
is the minimum Swift the package declares, with `--init` as the container's
PID 1 so the processes the tests leave behind are reaped. The suite runs as an
unprivileged user there, because a container's root bypasses the permission
checks the sandbox tests rely on (a read-only directory is writable to root)
and those tests fail. The release workflow's `build-linux` job builds the
Linux binaries with the Static Linux SDK (`swift sdk install` of the matching
`swift-<version>-RELEASE_static-linux` bundle, then
`swift build -c release --swift-sdk <arch>-swift-linux-musl`), strips them and
`upload-linux` adds them to the release; `--static-swift-stdlib` is not enough,
since Foundation would still load the host's libxml2, ICU and glibc 2.38.

The quickest way to try it without a Linux machine is a container with a
clean clone mounted; the build of swift-syntax needs several gigabytes of
memory, so give the container enough:

```bash
docker run --rm --memory 8g -v "$PWD":/work -w /work swift:6.3 \
  swift test --no-parallel
```

Do not share a `.build` directory between the two systems: SwiftPM writes the
macOS products under `.build/out/Products/Debug` (Swift Build) or
`.build/<triple>/debug` and the Linux ones under `.build/<triple>/debug`, and
the module caches of one break the build of the other. The tool itself reads
the products through the `.build/debug` link, which every build system keeps. Mount a clean clone, or pass `--scratch-path` on one side.

## CLI Smoke Checks

Use `swift run` so the executable comes from the checkout under test:

```bash
swift run swift-mutation-testing --help
swift run swift-mutation-testing --version
swift run swift-mutation-testing init Fixtures/CalcLibrary
```

The `init` command should generate a `.swift-mutation-testing.yml` file for the
fixture project. Remove that generated file before committing if you create it
inside the repository.

## Fixture Projects

The repository includes small projects for local validation:

- `Fixtures/CalcLibrary` is a Swift Package Manager fixture.
- `Fixtures/CalcApp` is an Xcode project fixture.
- `Fixtures/CalcModules` is a Swift Package Manager fixture with two library
  targets and a test target for each. The multi-module integration test runs
  it and checks that one build tests every mutant of both modules.
- `Fixtures/CalcWorkspace` is an Xcode workspace fixture, for the workspace
  integration tests.

Run the SPM fixture without a scheme or destination:

```bash
swift run swift-mutation-testing Fixtures/CalcLibrary
```

Run the Xcode fixture with its scheme and macOS destination:

```bash
swift run swift-mutation-testing Fixtures/CalcApp \
  --scheme CalcApp \
  --destination "platform=macOS"
```

## Claude Code Plugin

`.claude-plugin/` and `skills/` make the repository a Claude Code plugin
marketplace. After changing either, validate them with the Claude Code CLI:

```bash
claude plugin validate .
```

The only expected warning is the missing `version`. It is left out on purpose:
without it, Claude Code versions the plugin by commit, so users receive a new
skill as soon as it reaches `main`, instead of staying on a pinned copy.
`PluginManifestTests` checks the manifests and the skill's frontmatter in
`swift test`.

To try the skill before merging, load the checkout for one session:

```bash
claude --plugin-dir .
```

## Repository Hooks

Install the configured hooks before preparing commits:

```bash
pre-commit install
```

`.pre-commit-config.yaml` lists both `pre-commit` and `commit-msg` in
`default_install_hook_types`, so this one command installs both;
`pre-commit install --hook-type commit-msg` does the same for the second.

The hook set includes conventional commit validation (types `build`, `chore`,
`ci`, `docs`, `feat`, `fix`, `perf`, `refactor`, `revert`, `style`, `test`),
a commit-message check that refuses a description body and a
`Co-Authored-By` line (commit messages are a single line), common file checks
(including a refusal to commit to `main` and a 1000 KB limit per file),
codespell, SwiftLint (`--strict`), swift-format, Swift code duplication
detection (swift-cpd), Swift Marshal, and Gitleaks. Swift source changes
should pass SwiftLint and swift-format before review.

The `Commit Attribution` workflow (`.github/workflows/commit-attribution.yml`) repeats the `Co-Authored-By` refusal on the server, for every pull request and every push to `main`, and also refuses an AI attribution in the message or an Anthropic author. It runs `.github/scripts/check-commit-attribution.sh <revision-range>`, which you can run on a branch before pushing it, for example `.github/scripts/check-commit-attribution.sh origin/main..HEAD`.

To run all hooks on the current checkout:

```bash
pre-commit run --all-files
```
