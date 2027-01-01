# Installation

## Requirements

| | macOS | Linux |
|---|---|---|
| Projects | SwiftPM packages, Xcode projects and workspaces | SwiftPM packages only (see [Run on Linux](USAGE.MD#run-on-linux)) |
| System | macOS 15 or later, with Xcode 26 or later: the tool calls `/usr/bin/xcodebuild`, `/usr/bin/xcrun` and `/usr/bin/swift`, so it uses the Xcode that `xcode-select` (or `DEVELOPER_DIR`) selects | any distribution, x86_64 or aarch64 (tested on Ubuntu 22.04 and 24.04); no Xcode, and the pre-built binary is fully static, so it needs no particular glibc or shared library |
| Swift | comes with Xcode | a Swift 6.2 or later toolchain on `PATH`, as a `swift:6.2` or newer image provides: the tool runs `swift build` and the test product it builds, for the package under test, even when the tool itself is the pre-built binary |
| Simulators | simulator destinations, one clone of the simulator per worker | not applicable |
| Installation | Homebrew, mise, pre-built binary, build from source | mise, pre-built binary, build from source |

On either platform:

- Free disk space under `$TMPDIR`: the tool keeps a built copy of each project it runs on in `$TMPDIR/swift-mutation-testing` between runs (`/tmp/swift-mutation-testing` on a Linux where `TMPDIR` is unset; see [Kept sandboxes](USAGE.MD#kept-sandboxes))
- Swift 6.2 or later to build from source (`Package.swift` declares `swift-tools-version: 6.2`)

---

## Homebrew (recommended)

The fastest way to install `swift-mutation-testing` on macOS. The tap has no Linux bottle; on Linux install with [mise](#mise) or the [pre-built binary](#download-a-pre-built-binary).

```bash
brew tap ericodx/homebrew-tools
brew install swift-mutation-testing
```

Verify the installation:

```bash
swift-mutation-testing --version
# swift-mutation-testing 1.7.1 [arm64-macos15]
```

### Updating

```bash
brew upgrade swift-mutation-testing
```

### Uninstalling

```bash
brew uninstall swift-mutation-testing
brew untap ericodx/homebrew-tools  # optional
```

---

## mise

[mise](https://mise.jdx.dev) installs the binary of a published release through its `github` backend. `latest` follows the newest release; an exact version pins it in a `mise.toml` that the project commits, so everyone on the team and the CI run the same version.

```bash
mise use --global github:ericodx/swift-mutation-testing@latest
swift-mutation-testing --version
# swift-mutation-testing 1.8.1 [arm64-macos26]
```

To pin a version to one project instead, run the command at the project root with the version in place of `latest` and without `--global`. It writes the pin to `mise.toml`:

```toml
[tools]
"github:ericodx/swift-mutation-testing" = "1.8.1"
```

`latest` is resolved when the tool is installed or upgraded, and when mise's `minimum_release_age` setting is on it skips any release younger than that age; an exact version is installed either way. mise downloads the archives the [next section](#download-a-pre-built-binary) describes: `swift-mutation-testing-v<version>-macos.tar.gz` on a Mac, which serves Apple silicon only — on an Intel Mac, [build from source](#build-from-source) — and `swift-mutation-testing-v<version>-linux-<arch>.tar.gz` on Linux, where its `github` backend picks the archive of the machine's architecture.

### Updating

With `latest`, run `mise upgrade github:ericodx/swift-mutation-testing`. With a pinned version, run `mise use` again with the new version, or change the version in `mise.toml` and run `mise install`.

### Uninstalling

```bash
mise unuse --global github:ericodx/swift-mutation-testing   # drop --global for a project pin
```

---

## Download a pre-built binary

Pre-built binaries are published with every release on the [GitHub Releases page](https://github.com/ericodx/swift-mutation-testing/releases), each archive holding the single `swift-mutation-testing` executable:

| Archive | Built by the release workflow | Runs on |
|---|---|---|
| `swift-mutation-testing-v<version>-macos.tar.gz` | `swift build -c release` on a `macos-26` runner, which is Apple silicon | arm64 Macs only; on an Intel Mac, [build from source](#build-from-source) |
| `swift-mutation-testing-v<version>-linux-x86_64.tar.gz` | the Static Linux SDK (`--swift-sdk x86_64-swift-linux-musl`) in a `swift:6.2` container | any x86_64 Linux: the binary is fully static, with no glibc, ICU or libxml2 requirement |
| `swift-mutation-testing-v<version>-linux-aarch64.tar.gz` | the same, for `aarch64-swift-linux-musl` | any aarch64 Linux |

```bash
# Replace X.Y.Z with the desired version
VERSION="1.9.0"
curl -L "https://github.com/ericodx/swift-mutation-testing/releases/download/v${VERSION}/swift-mutation-testing-v${VERSION}-macos.tar.gz" \
  | tar -xz

# On Linux, take the archive of the machine's architecture instead
curl -L "https://github.com/ericodx/swift-mutation-testing/releases/download/v${VERSION}/swift-mutation-testing-v${VERSION}-linux-$(uname -m).tar.gz" \
  | tar -xz

# Move to a directory in your PATH
sudo mv swift-mutation-testing /usr/local/bin/
```

The Linux binaries are stripped, so a crash prints addresses rather than symbol names. The Linux run still needs a Swift toolchain on `PATH` to build and test the package under test, as a `swift:6.2` or newer image provides.

Verify:

```bash
swift-mutation-testing --version
```

---

## Build from source

Requires Swift 6.2 or later. Check your version with `swift --version`.

```bash
git clone https://github.com/ericodx/swift-mutation-testing.git
cd swift-mutation-testing
swift build -c release
```

The compiled binary is at `.build/release/swift-mutation-testing`. Copy it to a directory in your `PATH`:

```bash
sudo cp .build/release/swift-mutation-testing /usr/local/bin/
```

---

## Run without installing (SPM)

If you have the repository cloned locally, you can run the tool directly without a global install:

```bash
# From the swift-mutation-testing repository root
swift run swift-mutation-testing /path/to/your/project --scheme MyScheme --destination "platform=macOS"

# Or point to the package from another directory
swift run --package-path /path/to/swift-mutation-testing swift-mutation-testing /path/to/your/project --scheme MyScheme --destination "platform=macOS"
```

---

## Claude Code plugin (AI coding agents)

The repository is also a [Claude Code](https://code.claude.com) plugin marketplace. Its plugin adds a skill that teaches Claude to run `swift-mutation-testing`, read the report and write the tests that kill surviving mutants. The skill calls the CLI, so install the CLI first with one of the methods above.

From your shell:

```bash
claude plugin marketplace add ericodx/swift-mutation-testing
claude plugin install swift-mutation-testing@swift-mutation-testing
```

Or inside a Claude Code session:

```
/plugin marketplace add ericodx/swift-mutation-testing
/plugin install swift-mutation-testing@swift-mutation-testing
```

Run `/reload-plugins` or start a new session, then ask Claude in a Swift project something like *"how good are the tests in this package?"*.

To install the plugin for everyone who works on a project, add `--scope project` to both commands. That records the plugin in the project's `.claude/settings.json`.

### Updating the plugin

The plugin has no pinned version: it follows the repository's commits, so every change to the skill on `main` is a new version. Claude Code auto-updates third-party marketplaces only when you turn it on in `/plugin` → **Marketplaces**. Otherwise, update by hand:

```bash
claude plugin marketplace update swift-mutation-testing
claude plugin update swift-mutation-testing@swift-mutation-testing
```

The skill describes the CLI on `main`. When a skill step uses a flag your installed CLI does not have, upgrade the CLI (`brew upgrade swift-mutation-testing`).

### Uninstalling the plugin

```bash
claude plugin uninstall swift-mutation-testing@swift-mutation-testing
claude plugin marketplace remove swift-mutation-testing  # optional
```

---

## Verify the installation

```bash
swift-mutation-testing --version   # print version
swift-mutation-testing --help      # print all available options and flags
swift-mutation-testing init /path/to/project  # generate a starter .swift-mutation-testing.yml
```

`--version` names the platform the binary runs on after the version: `swift-mutation-testing 1.9.0 [arm64-macos26]` on a Mac (the macOS major version of the machine), `swift-mutation-testing 1.9.0 [x86_64-linux]` or `[arm64-linux]` on Linux.
