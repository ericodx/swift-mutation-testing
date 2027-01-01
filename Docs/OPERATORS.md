# Operators

Every operator has a **tier**, and the tier comes from measured data, not from opinion. A run takes the operators up to a tier (`--operator-tier`, or `operator-tier` in the file; see [USAGE.MD](USAGE.MD#operator-tiers)): `default` is what runs when nothing is said, `experimental` holds every operator.

## Tiers

| Tier | Every criterion must hold |
|---|---|
| `default` | median kill rate ≥ 70%, unviable ≤ 5%, equivalent ≤ 10% |
| `experimental` | the rest, or insufficient data: fewer than 3 projects with at least 10 mutants of the operator |

The limits were proposed before any data existed. A campaign may show they need to move; every change is recorded under [Decisions](#decisions) with its reason. The first campaign moved one: a project qualifies with 10 mutants of an operator, not 30. Until 2027-01-01 there was a third tier, `conservative`, with these limits, and `default` had looser ones (median ≥ 40%, unviable ≤ 15%, equivalent ≤ 25%); no operator ever sat between the two, so the tiers were merged and `default` kept the stricter limits.

## Metrics

Every number comes from the tool's own JSON reports, one per project, read by `.github/scripts/operator-campaign/campaign.swift aggregate`; the per-(operator, project) rows are in [`operators/results.csv`](operators/results.csv). A *cell* below is one operator in one project.

| Metric | Definition |
|---|---|
| Generated | mutants the operator produced in the project, every status included |
| Detected / undetected | detected = killed + timeout; undetected = survived + no coverage, the score's own split |
| Kill rate | detected ÷ (detected + undetected), per cell; unviable mutants are outside both sides, as in the score |
| Median kill rate | the median of the kill rates of the *qualified* cells of the operator, one value per project, so a project with 600 mutants weighs the same as one with 12 |
| Unviable | unviable ÷ generated over all the operator's cells, qualified or not: a mutant that does not compile is the operator's doing, whatever the project |
| No coverage | no coverage ÷ generated, per cell; reported, not a criterion |
| Cost per mutant | the mean `duration` of the operator's mutants, the time their tests took, cached results excluded; it says what a run spends on the operator, and it depends on the suite and on the stop rule, so compare operators within a project rather than projects with each other |
| Equivalent (reviewed) | equivalent ÷ (equivalent + not equivalent) over the operator's hand-reviewed survivors, every project together; the count in parentheses is the reviews behind the share. A review marked *not measurable* counts on neither side |
| Qualified projects | a cell qualifies when it holds at least 10 mutants of the operator (`--min-mutants`); an operator needs 3 qualified cells to be judged at all, else it is `experimental` for insufficient data |

The tier then follows the [criteria](#tiers) in that order: fewer than 3 qualified projects, or a median kill rate under 70%, or more than 5% unviable, is `experimental`; otherwise at most 10% equivalent is `default`; the rest is `experimental`. An operator with the kill rates to qualify but no reviewed survivor yet is *pending review*.

## Current tiers

Assigned on 2026-10-05 from the second run of the record campaign, by the criteria above, confirmed on 2027-01-01 by the third campaign, which measured the four operators added in December 2026, and restated the same day when `conservative` was merged into `default`:

| Tier | Operators | What it buys |
|---|---|---|
| `default` | `LogicalOperatorReplacement`, `NegateConditional`, `SwapTernary` | the everyday run and CI: median kill rate ≥ 89%, no unviable mutant to speak of, fewer than one survivor in ten equivalent. `BooleanLiteralReplacement` qualified for the looser `default` of the time on the first run's 33 reviews (12% equivalent) and missed its 25% limit on the second run's 61 (27.9%): `atomically:`, `withIntermediateDirectories:` and `isDirectory:` flags whose other value nothing can observe. Since then the everyday run is the set that meets the strict criteria |
| `experimental` | `BooleanLiteralReplacement`, `RelationalOperatorReplacement`, `RemoveSideEffects`, `ArithmeticOperatorReplacement`; `SwapRangeOperator` and `CompoundAssignmentReplacement`, which fail the unviable limit (45% and 32% of their mutants do not compile); `RemoveVoidFunctionBody` and `SwapSwitchCaseBodies`, which meet every `default` criterion on the survivors that exist (11 and 22, all reviewed) and wait for the 30 reviews a promotion asks | the deep run, `--operator-tier experimental`, for when someone will read the survivors: kill rates from 73% to 92%, but between one survivor in four (`Boolean`, `RemoveSideEffects`, `Arithmetic`) and one in three (`Relational`) is equivalent, and `Relational` alone is a quarter of all mutants |

A run with no `operator-tier` takes `default`. Before the record campaign every operator ran by default; a score computed then and one computed now are not comparable, and `Docs/USAGE.MD` says so.

## Results of the record campaign

Third campaign, run on 2027-01-01 (this repository last), with `swift-mutation-testing 0.0.0-dev [arm64-macos26]` built from `9684a61bae`, swift-driver version: 1.168.6 Apple Swift version 6.4.4, on Apple M4 Max, Version 26.7.3 (Build 25G342). The second run, of 2026-10-05, is kept under [Decisions](#decisions). Every number below comes from [`operators/results.csv`](operators/results.csv) and [`operators/equivalence.csv`](operators/equivalence.csv), written by `aggregate` and `sample` over the reports of that run.

### Operators

| Operator | Tier by the criteria | Projects (≥ 10 mutants) | Median kill rate | Unviable | Equivalent (reviewed) | Cost per mutant |
|---|---|---|---|---|---|---|
| `ArithmeticOperatorReplacement` | experimental | 4 of 5 | 91.8% | 17.3% | 27.3% (33) | 1442 ms |
| `BooleanLiteralReplacement` | experimental | 5 of 5 | 77.4% | 8.3% | 27.9% (61) | 8447 ms |
| `CompoundAssignmentReplacement` | experimental | 3 of 4 | 80.0% | 32.3% | 0.0% (6) | 2151 ms |
| `LogicalOperatorReplacement` | default | 4 of 5 | 89.2% | 0.0% | 9.1% (33) | 2689 ms |
| `NegateConditional` | default | 5 of 5 | 98.4% | 0.0% | 8.1% (37) | 1595 ms |
| `RelationalOperatorReplacement` | experimental | 5 of 5 | 86.0% | 6.2% | 32.6% (86) | 3970 ms |
| `RemoveSideEffects` | experimental | 5 of 5 | 73.2% | 1.7% | 28.0% (82) | 11188 ms |
| `RemoveVoidFunctionBody` | default | 4 of 5 | 92.4% | 0.0% | 9.1% (11) | 4599 ms |
| `SwapRangeOperator` | experimental | 4 of 5 | 91.7% | 45.3% | 12.5% (8) | 3297 ms |
| `SwapSwitchCaseBodies` | default | 3 of 5 | 91.4% | 0.0% | 0.0% (22) | 7477 ms |
| `SwapTernary` | default | 4 of 5 | 97.1% | 0.0% | 7.1% (14) | 1042 ms |

`RemoveSideEffects` survivors on logging and metrics calls are what `exclude-calls` is for (see [Excluding calls](USAGE.MD#excluding-calls)): a project that names them trades those equivalents for a smaller, meaningful set. The numbers above were measured without the option.

The tier column is what the criteria give for the numbers in the row; the tiers in force are in [Current tiers](#current-tiers) above, with the decisions that led there.

### Projects

| Project | Commit | Mutants | Score | Killed / survived / timeouts / no coverage / unviable | Integrity warnings | Wall time |
|---|---|---|---|---|---|---|
| swift-algorithms | `87e50f483c` | 1196 | 87.2% | 897 / 113 / 24 / 22 / 140 | 0 | 7 min |
| swift-argument-parser | `6a52f32511` | 952 | 66.2% | 566 / 203 / 4 / 88 / 91 | 0 | 7 min |
| swift-log | `9c6fb14227` | 283 | 80.9% | 223 / 37 / 2 / 16 / 5 | 0 | 2 min |
| swift-cpd | `7c4e7bb5e3` | 1101 | 92.2% | 973 / 84 / 22 / 0 / 22 | 1 | 8 min |
| swift-mutation-testing | `9684a61bae` | 2657 | 91.0% | 2323 / 229 / 14 / 1 / 90 | 23 | 66 min |

`swift-cpd` runs at the `main` commit that fixed its test helper (ericodx/swift-cpd#39: the executable was looked up through `Bundle.allBundles`, which finds no `.xctest` under `swiftpm-testing-helper`, so the suite failed before any mutation); no release carries the fix yet. Its one integrity warning is a failure of its own suite in a run where the mutant never ran; it is listed in its report and counts as a kill in its score. This repository's run is the one that matters most to the tool itself: 2657 mutants at 91.0% over every operator, with 23 integrity warnings, all kills without activation under fifteen workers; over the `default` tier's three operators the same report scores 98.8% before the check for false kills described under [Decisions](#decisions), and the score on the README badge comes from that check. The wall times are a third of the record run's: the discovery and execution work of October to December 2026 (#209 to #230) sits between the two. There is no Xcode app in this campaign.

### Review of survivors

Up to 20 survivors per (operator, project), drawn with seed 20261001, each read in its source and classified. The 2027-01-01 campaign reviewed the four new operators only: every survivor they left, 47 in all, since none of them reached the 20-per-cell cap; the seven older operators keep the reviews of the record run:

| Operator | Sampled | Equivalent | Not equivalent | Not measurable | Equivalent share |
|---|---|---|---|---|---|
| `ArithmeticOperatorReplacement` | 33 | 9 | 24 | 0 | 27.3% |
| `BooleanLiteralReplacement` | 61 | 17 | 44 | 0 | 27.9% |
| `CompoundAssignmentReplacement` | 6 | 0 | 6 | 0 | 0.0% |
| `LogicalOperatorReplacement` | 33 | 3 | 30 | 0 | 9.1% |
| `NegateConditional` | 37 | 3 | 34 | 0 | 8.1% |
| `RelationalOperatorReplacement` | 86 | 28 | 58 | 0 | 32.6% |
| `RemoveSideEffects` | 82 | 23 | 59 | 0 | 28.0% |
| `RemoveVoidFunctionBody` | 11 | 1 | 10 | 0 | 9.1% |
| `SwapRangeOperator` | 8 | 1 | 7 | 0 | 12.5% |
| `SwapSwitchCaseBodies` | 22 | 0 | 22 | 0 | 0.0% |
| `SwapTernary` | 14 | 1 | 13 | 0 | 7.1% |

Every verdict carries a one-line reason in the CSV. The first run of this campaign had 21 *not measurable* survivors — branches of an `#if` the macOS build leaves out, which no test on the machine can reach; discovery now skips those branches, and this run has none.

### Per project and operator

| Project | Operator | Generated | Detected | Survived | No coverage | Unviable | Kill rate | Cost per mutant |
|---|---|---|---|---|---|---|---|---|
| swift-algorithms | `ArithmeticOperatorReplacement` | 152 | 139 | 7 | 3 | 3 | 93.3% | 1244 ms |
| swift-algorithms | `BooleanLiteralReplacement` | 64 | 24 | 4 | 3 | 33 | 77.4% | 3087 ms |
| swift-algorithms | `CompoundAssignmentReplacement` | 5 | 5 | 0 | 0 | 0 | 100.0% | 6197 ms |
| swift-algorithms | `LogicalOperatorReplacement` | 15 | 14 | 1 | 0 | 0 | 93.3% | 4528 ms |
| swift-algorithms | `NegateConditional` | 184 | 181 | 2 | 1 | 0 | 98.4% | 1366 ms |
| swift-algorithms | `RelationalOperatorReplacement` | 585 | 434 | 87 | 4 | 60 | 82.7% | 1140 ms |
| swift-algorithms | `RemoveSideEffects` | 49 | 33 | 10 | 6 | 0 | 67.3% | 3139 ms |
| swift-algorithms | `RemoveVoidFunctionBody` | 9 | 4 | 0 | 5 | 0 | 44.4% | 4349 ms |
| swift-algorithms | `SwapRangeOperator` | 69 | 24 | 1 | 0 | 44 | 96.0% | 1663 ms |
| swift-algorithms | `SwapSwitchCaseBodies` | 5 | 4 | 1 | 0 | 0 | 80.0% | 443 ms |
| swift-algorithms | `SwapTernary` | 59 | 59 | 0 | 0 | 0 | 100.0% | 741 ms |
| swift-argument-parser | `ArithmeticOperatorReplacement` | 39 | 14 | 2 | 0 | 23 | 87.5% | 543 ms |
| swift-argument-parser | `BooleanLiteralReplacement` | 113 | 60 | 38 | 11 | 4 | 55.0% | 1224 ms |
| swift-argument-parser | `CompoundAssignmentReplacement` | 14 | 8 | 1 | 1 | 4 | 80.0% | 913 ms |
| swift-argument-parser | `LogicalOperatorReplacement` | 31 | 20 | 9 | 2 | 0 | 64.5% | 1470 ms |
| swift-argument-parser | `NegateConditional` | 186 | 151 | 23 | 12 | 0 | 81.2% | 772 ms |
| swift-argument-parser | `RelationalOperatorReplacement` | 266 | 137 | 59 | 22 | 48 | 62.8% | 1223 ms |
| swift-argument-parser | `RemoveSideEffects` | 120 | 46 | 45 | 22 | 7 | 40.7% | 997 ms |
| swift-argument-parser | `RemoveVoidFunctionBody` | 45 | 25 | 6 | 14 | 0 | 55.6% | 1266 ms |
| swift-argument-parser | `SwapRangeOperator` | 22 | 15 | 2 | 0 | 5 | 88.2% | 587 ms |
| swift-argument-parser | `SwapSwitchCaseBodies` | 60 | 47 | 10 | 3 | 0 | 78.3% | 511 ms |
| swift-argument-parser | `SwapTernary` | 56 | 47 | 8 | 1 | 0 | 83.9% | 678 ms |
| swift-cpd | `ArithmeticOperatorReplacement` | 138 | 120 | 13 | 0 | 5 | 90.2% | 759 ms |
| swift-cpd | `BooleanLiteralReplacement` | 70 | 62 | 8 | 0 | 0 | 88.6% | 2384 ms |
| swift-cpd | `CompoundAssignmentReplacement` | 15 | 9 | 5 | 0 | 1 | 64.3% | 2736 ms |
| swift-cpd | `LogicalOperatorReplacement` | 47 | 40 | 7 | 0 | 0 | 85.1% | 2035 ms |
| swift-cpd | `NegateConditional` | 284 | 282 | 2 | 0 | 0 | 99.3% | 1692 ms |
| swift-cpd | `RelationalOperatorReplacement` | 300 | 265 | 35 | 0 | 0 | 88.3% | 2035 ms |
| swift-cpd | `RemoveSideEffects` | 128 | 114 | 9 | 0 | 5 | 92.7% | 2008 ms |
| swift-cpd | `RemoveVoidFunctionBody` | 32 | 32 | 0 | 0 | 0 | 100.0% | 4223 ms |
| swift-cpd | `SwapRangeOperator` | 32 | 20 | 1 | 0 | 11 | 95.2% | 495 ms |
| swift-cpd | `SwapSwitchCaseBodies` | 35 | 32 | 3 | 0 | 0 | 91.4% | 1142 ms |
| swift-cpd | `SwapTernary` | 20 | 19 | 1 | 0 | 0 | 95.0% | 1705 ms |
| swift-log | `ArithmeticOperatorReplacement` | 5 | 2 | 3 | 0 | 0 | 40.0% | 306 ms |
| swift-log | `BooleanLiteralReplacement` | 28 | 19 | 6 | 3 | 0 | 67.9% | 355 ms |
| swift-log | `LogicalOperatorReplacement` | 7 | 7 | 0 | 0 | 0 | 100.0% | 109 ms |
| swift-log | `NegateConditional` | 27 | 25 | 2 | 0 | 0 | 92.6% | 156 ms |
| swift-log | `RelationalOperatorReplacement` | 55 | 43 | 6 | 1 | 5 | 86.0% | 164 ms |
| swift-log | `RemoveSideEffects` | 82 | 60 | 17 | 5 | 0 | 73.2% | 934 ms |
| swift-log | `RemoveVoidFunctionBody` | 67 | 59 | 1 | 7 | 0 | 88.1% | 161 ms |
| swift-log | `SwapRangeOperator` | 1 | 1 | 0 | 0 | 0 | 100.0% | 184 ms |
| swift-log | `SwapSwitchCaseBodies` | 6 | 6 | 0 | 0 | 0 | 100.0% | 150 ms |
| swift-log | `SwapTernary` | 5 | 3 | 2 | 0 | 0 | 60.0% | 255 ms |
| swift-mutation-testing | `ArithmeticOperatorReplacement` | 164 | 106 | 3 | 0 | 55 | 97.2% | 2728 ms |
| swift-mutation-testing | `BooleanLiteralReplacement` | 220 | 180 | 35 | 1 | 4 | 83.3% | 15874 ms |
| swift-mutation-testing | `CompoundAssignmentReplacement` | 28 | 13 | 0 | 0 | 15 | 100.0% | 915 ms |
| swift-mutation-testing | `LogicalOperatorReplacement` | 119 | 116 | 3 | 0 | 0 | 97.5% | 3185 ms |
| swift-mutation-testing | `NegateConditional` | 598 | 592 | 6 | 0 | 0 | 99.0% | 1941 ms |
| swift-mutation-testing | `RelationalOperatorReplacement` | 649 | 579 | 68 | 0 | 2 | 89.5% | 8385 ms |
| swift-mutation-testing | `RemoveSideEffects` | 459 | 360 | 97 | 0 | 2 | 78.8% | 18882 ms |
| swift-mutation-testing | `RemoveVoidFunctionBody` | 122 | 118 | 4 | 0 | 0 | 96.7% | 8383 ms |
| swift-mutation-testing | `SwapRangeOperator` | 35 | 19 | 4 | 0 | 12 | 82.6% | 9771 ms |
| swift-mutation-testing | `SwapSwitchCaseBodies` | 140 | 132 | 8 | 0 | 0 | 94.3% | 12612 ms |
| swift-mutation-testing | `SwapTernary` | 123 | 122 | 1 | 0 | 0 | 99.2% | 1276 ms |

## Reproducing the campaign

The campaign is three commands of a Foundation-only script, run from the root of this repository, plus one afternoon of reading. It needs a release build of the tool, Xcode's toolchain and the network for the clones.

```bash
swift build -c release
swift .github/scripts/operator-campaign/campaign.swift run .github/scripts/operator-campaign/corpus.json out/campaign \
    --tool "$PWD/.build/release/swift-mutation-testing"
```

`run` clones each project of [`corpus.json`](../.github/scripts/operator-campaign/corpus.json) at its commit into a temporary directory, runs the tool over it with `--no-cache --operator-tier experimental` and the project's own arguments (test target, exclusions, timeout), and leaves three files per project in the output directory: the JSON report, the console output and a `meta.json` with the commit, the tool and Swift versions, the machine, the date and the wall time. The entry `"."` is this repository, run from the working tree at `HEAD`. The whole corpus took about four hours on an Apple M4 Max in the record run, two and a half of them this repository's run; this repository's run alone took 67 minutes on 2026-10-08, 94 minutes on 2026-10-13 and 118 minutes on 2026-10-19.

```bash
swift .github/scripts/operator-campaign/campaign.swift sample out/campaign --csv out/equivalence.csv
```

`sample` draws up to 20 survivors per (operator, project) with a fixed seed (20261001), so the same reports give the same draw, and writes them with empty `verdict` and `note` columns. Those are filled by hand, one survivor at a time, read in its source: `equivalent` when no input could make the mutated program behave differently through anything observable, `not-equivalent` when some input could, even if no test checks it, and `not-measurable` only for code the build leaves out. A doubt is resolved as *not equivalent*, which never demotes an operator. The verdicts of the record campaign are in [`operators/equivalence.csv`](operators/equivalence.csv), keyed by the mutant's fingerprint, so a rerun that draws the same survivor can carry its verdict over; `sample` refuses to overwrite a file that may hold reviews unless told `--force`.

```bash
swift .github/scripts/operator-campaign/campaign.swift aggregate out/campaign \
    --markdown Docs/operators/results.md --csv Docs/operators/results.csv --equivalence out/equivalence.csv
```

`aggregate` computes the [metrics](#metrics) and the tier by the criteria for every operator, and the per-cell table. `campaign.swift check` aggregates a small fixture under `.github/scripts/operator-campaign/check/` and compares with its expected output; the pull-request workflow runs it, so the arithmetic cannot drift unnoticed.

**What to expect between runs.** Discovery is deterministic: the same commit of a project and the same commit of the tool give the same mutants. Kills are stable — `swift-algorithms` reported the same 857 kills in six runs — and the survivors with them, so the sample, and the verdicts that carry over, barely move. What moves is the handful of mutants at the edge of the timeout, and the integrity warnings of a suite that is not deterministic under load (`swift-cpd` had 3 in one run and 7 in the next, on the same commits). A kill rate moving by more than a point between two runs on the same commits is a signal to look at the console output, not at the operator. A different machine changes the cost per mutant and the wall times, nothing else.

## Decisions

**2027-01-01 — mutants the syntax tree says cannot compile are no longer generated (#328).** Reading the 348 unviable mutants of the third campaign with their source lines showed that 175 fail for reasons known before any type is: the token is the name of an operator declaration or the `==` of a `where` requirement (115, `RelationalOperatorReplacement`); a boolean literal in a `switch` case pattern no other case covers, or the `true` of `while true` (41, `BooleanLiteralReplacement`); a call that is the sole statement of a `guard` `else`, or the sole or last statement of a block that must yield a value (14, `RemoveSideEffects`); the bare `...` of `xs[...]` (5, `SwapRangeOperator`). The four visitors now skip those positions; the rules are described with each operator in the [code-base page](CodeBase/04-mutation-operators.md).

- *Measured on the plans, not on a run.* `plan --operator-tier experimental` over the five corpus projects at the commits of the third campaign, with the tool before and after the change, compared mutant by mutant at its position: 193 mutants disappear (133 relational, 47 boolean, 8 side-effect removals, 5 range swaps) and none appears or moves. The boolean pattern literals that disappear are the 39 the campaign listed as unviable, to the one; the relational and range ones are, by construction, only the declaration names, `where` requirements and operand-less `...`. The 8 `while true` flips include the campaign's 2 unviable and 6 that compiled into a loop that never runs: they go by the same rule `NegateConditional` has always used.
- *Fewer side-effect removals than the count above.* A first cut that skipped the sole statement of every `#if` clause also dropped viable mutants — `os_unfair_lock_lock` under `#if canImport(os)` in a `Void` function, a `_log` call in an `#else` — so the rule asks whether the block yields a value, and 8 of the 14 campaign cases are caught. The other 6 stay as unviable mutants of a run.
- *What it changes for a user.* No verdict: every mutant that disappears failed to compile. The unviable rates of the three operators the campaign measured above drop toward 0% on the next run; their tiers do not move, since the equivalent-survivor rates are what keeps them `experimental`. The result cache is untouched. A fingerprint carried the ordinal of its mutant among the same file, declaration, operator and replacement, so 88 mutants across the corpus that followed a skipped one in their declaration got a new fingerprint; #337 replaced the ordinal with the statement's text the same day, so this no longer happens.

**2027-01-01 — `conservative` merged into `default`.** After the third campaign the two tiers still held the same three operators, as they had since the first: no operator ever met the looser limits of `default` (median ≥ 40%, unviable ≤ 15%, equivalent ≤ 25%) without meeting the stricter ones of `conservative` (≥ 70%, ≤ 5%, ≤ 10%). `BooleanLiteralReplacement` is the one that came close, and it fell out of the looser tier on the second sample. Two names for one set told users nothing, so the tiers are two: `default` and `experimental`.

- *`default` keeps the stricter limits.* The everyday run is what people trust without reading survivors, and the precedent says the looser limits let in an operator that did not hold. An operator that meets only the looser limits stays `experimental`; none does today, so the default set, its fingerprints, caches, plans and baselines do not change.
- *`--operator-tier conservative`, and `operator-tier: conservative` in the file, are a usage error that says what to do:* `--operator-tier 'conservative' was merged into 'default'; use 'default'`. No alias: a name without a meaning of its own would outlive the reason it existed.
- *`campaign.swift` assigns by the single criterion.* The tables above are re-aggregated from the third campaign's reports with it; the three operators read `default` where they read `conservative`, and nothing else moves.

**2027-01-01 — third campaign: the four operators added in December 2026 measured.** Five projects with reports, at the commits of the record run (this repository at `9684a61bae`), with the tool built from that commit, Swift 6.4.4 and the Apple M4 Max of the earlier runs; the tables under [Results of the record campaign](#results-of-the-record-campaign) now show this run. 47 survivors reviewed: every survivor the four new operators left, since none of them reached the 20-per-cell cap; the seven older operators keep the reviews of the record run, and their tiers do not move.

- *`SwapRangeOperator` is `experimental` on 45.3% unviable.* 159 mutants, 4 projects qualified, median kill rate 91.7%, 1 of 8 survivors equivalent (`random(in: 0..<1)` against `0...1`). What fails is the unviable limit: a `..<` whose `Range` feeds an API typed `Range` (`Index(base.startIndex..<end)`, `tokens[start ..< end]` into a function that wants `Range`) does not compile as a `ClosedRange`, and that is most of the operator's output in `swift-algorithms` (44 of 69).
- *`CompoundAssignmentReplacement` is `experimental` on 32.3% unviable.* 62 mutants, 3 projects qualified, median kill rate 80.0%, none of 6 survivors equivalent. The unviable mutants are `+=` on a `String`, an array or a set whose right operand is not a literal (`lines += other`), where `-=` does not exist; the literal rule cannot see them.
- *`RemoveVoidFunctionBody` meets every criterion of the strict tier and stays `experimental` for now.* 275 mutants, 4 projects qualified, median kill rate 92.4%, 0.0% unviable, 1 of 11 survivors equivalent (`hash(into:)` of a class hashed by identity; the other ten are real gaps: a lock left uninitialized, default values never set, completion scripts ignored). Eleven is every survivor the corpus has, not a sample, but the rule set before the campaign asks for 30 reviews before any promotion, because `BooleanLiteralReplacement` passed on 33 and failed on 61. The operator is promoted when a campaign has 30 reviewable survivors.
- *`SwapSwitchCaseBodies` meets every criterion of the strict tier and stays `experimental` for the same reason.* 246 mutants, 3 projects qualified (`swift-algorithms` and `swift-log` have 5 and 6), median kill rate 91.4%, 0.0% unviable, none of 22 survivors equivalent: swapped labels, swapped parsing strategies, swapped counters, all observable and none asserted. 22 reviews are short of 30.
- *Mutants that compile but do nothing are the cost of the two operators that stay for unviability.* An unviable mutant costs a build, not a test run; `SwapRangeOperator` spent 3297 ms per viable mutant and `CompoundAssignmentReplacement` 2151 ms.
- *The self-run: 2657 mutants, 91.0% over every operator, in 66 minutes.* 2323 killed, 229 survived, 14 timeouts, 1 mutant without coverage, 90 unviable; 23 integrity warnings, kills without activation under fifteen workers, counted as kills as in the earlier runs.
- *98.3% on the `default` tier, after the check for false kills.* As reported, its three operators give 830 kills and 10 survivors, 98.8%. 34 of those kills were suspect: credited to a test that killed mutants across five or more files, or recorded without activation. Rerun alone, four workers, 30 were killed again by a test of their own file and with activation; 4 survived: `LogicalOperatorReplacement` in `CloneName.swift` (two) and `SandboxFactory.swift`, `NegateConditional` in `SandboxFactory.swift`. Corrected, the tier has 826 kills and 14 survivors, 98.3%, the number of the 2026-12-29 run; the README badge keeps it.
- *No tier moved.* The release notes name the four operators as `experimental`; the `default` run is unchanged, so scores, `--min-score` thresholds and baselines keep their meaning and no timing comparison on `swift-cpd` applies.

**2026-12-31 — `SwapRangeOperator`, `RemoveVoidFunctionBody`, `CompoundAssignmentReplacement` and `SwapSwitchCaseBodies` added as `experimental`.** The first swaps `...` and `..<` between two operands; the second empties the body of a function that returns nothing; the third swaps `+=` ↔ `-=` and `*=` ↔ `/=`; the fourth swaps the bodies of two adjacent `switch` cases. The compound forms are an operator of their own rather than rows in `ArithmeticOperatorReplacement`'s table: the arithmetic operator's numbers above describe the mutants it produces today, and widening its table would change that set and its fingerprints. They enter the registry with no campaign data, as [CONTRIBUTING.md](../CONTRIBUTING.md#mutation-operators) asks of every new operator; the next campaign over the corpus measures them with the other experimental operators and assigns their tiers by the criteria above.

**2026-10-04 — first campaign.** Four projects with reports (`swift-algorithms`, `swift-argument-parser`, `swift-log`, this repository), 202 survivors reviewed.

- *Calibration: a project qualifies with 10 mutants of an operator, not 30.* The criteria asked for three projects with 30 mutants each; `LogicalOperatorReplacement` had them in two, because the `#if` conditions that inflated its count in `swift-log` stopped being mutants during this campaign. With 10, it is judged on three projects' data — 87.5% median kill rate, no unviable mutant, one equivalent in twelve — and lands in `conservative`. The other limits stayed as proposed.
- *The strict `default` limit (25% equivalent) was kept, and three operators left the default run.* Relaxing it to 50% would have kept `RelationalOperatorReplacement` and `RemoveSideEffects` in `default`, but their equivalents are systematic — `reserveCapacity(n ± 1)`, a `> 0` under a `!= 0` guard, a performance heuristic choosing between two paths with the same result, a dropped `hasher.combine` — and come back as survivors in every run. A default run that reports one false survivor in three is not a safe one, and `Relational` alone is more than half of the mutants of a typical project, so leaving it out also halves the run. They remain one flag away.
- *`ArithmeticOperatorReplacement` is `experimental`* on 61.5% equivalents (13 reviewed; `+ 1`/`- 1` in capacity hints and offsets) and 14.8% unviable.
- *Review verdicts are the reviewer's reading of the code, not an execution.* A doubt was resolved as *not equivalent*, which does not demote. 21 survivors were *not measurable*: branches of an `#if` the macOS build leaves out.
- *What the campaign changed in the tool.* Twelve defects in discovery and schematization were found and fixed before these numbers were taken; the report at a commit before them would not be comparable.

**2026-10-05 — record campaign, second run.** Five projects with reports: `swift-cpd` is back at the `main` that fixes its test helper, and the three items the first run left open are closed before the numbers were taken. 346 survivors reviewed in all, 199 of them new to this run.

- *Branches of an `#if` the build leaves out no longer produce mutants.* The first run's 21 *not measurable* survivors — Windows, FreeBSD and Android branches — were never a verdict on the operator; discovery now asks SwiftIfConfig which clauses the macOS build keeps, and drops the points in the others. An `#if` on a module the tool does not know keeps every clause. Across the four packages of the first run, 41 mutants disappeared this way — 9 in `swift-algorithms`, 17 in `swift-argument-parser`, 15 in `swift-log` — every one a survivor or a no-coverage mutant; not one kill changed.
- *This repository measures itself truthfully now.* The first run's 100% came with 147 integrity warnings: inside the tool's own sandbox the integration suites ran on `Fixtures/` as a tree of links, their pipeline escaped the sandbox, every one of them failed, and the stop rule ended most mutants' runs on that failure instead of on a test that saw the mutant — and a test whose *name* mentions `EXC_BAD_INSTRUCTION` made the parser call the kill a crash. Each integration test now works on a private copy of its fixture made of real files, the executors free their sandbox on every exit, three tests no longer measure time, and a failing test names the kill whatever a test's name says (#121). This run: 1275 mutants, 80.9%, 239 survivors — 94 of them reviewed, 15 equivalent — and 3 warnings. The README badge moves from 100% to the `default` tier's 93.4%.
- *One tier moved.* The three `conservative` operators keep their tier with more data behind them; `LogicalOperatorReplacement` now qualifies on four projects. `BooleanLiteralReplacement` leaves `default`: 17 of 61 reviewed survivors are equivalent, 27.9% against the 25% limit, where the first run had 4 of 33. The new ones are of a kind — `atomically:`, `withIntermediateDirectories:`, `isDirectory:` and `keepingCapacity:` flags whose other value changes nothing observable, hash tags, help flags and workaround properties nothing reads — and they would come back in every run. By the criteria it is `experimental`, and `default` is now the same set as `conservative`; the limit was not moved to keep it, for the reason the first entry gives: a default run that reports one false survivor in four is not a safe one. `RemoveSideEffects` (28.0%) and `ArithmeticOperatorReplacement` (27.3%, down from 61.5% now that 33 are reviewed instead of 13) sit just past the same line; `RelationalOperatorReplacement` stays at a third.

**2026-10-08 — this repository's self-run, repeated for the badge.** Only the entry `"."` of the corpus, with its arguments, at `3742959e24`, with the tool, Swift and machine of the record run; the other projects were not rerun, so the table under [Projects](#projects) keeps the record run.

- *1645 mutants, 99.2% over every operator.* 1595 killed, 13 survived, no timeouts, no mutant without coverage, 37 unviable, in 67 minutes. The 8 integrity warnings are listed in the console output and count as kills, as in the record run.
- *99.8% on the `default` tier.* Its three operators give 564 kills and 1 survivor (`NegateConditional` in `XcodeContainerLocator.swift`). The README badge shows this number.
- *No tier moved.* The rise from 80.9% comes from the tests added between the two runs, not from a change in the operators. The 13 survivors were not reviewed for equivalence, so this run gives the criteria nothing new.

**2026-10-13 — this repository's self-run, repeated after #176.** Only the entry `"."` of the corpus, with its arguments, at `6e54be2ffd`, with the tool built from that commit, Swift 6.4 and the Apple M4 Max of the earlier runs; the table under [Projects](#projects) still keeps the record run.

- *1672 mutants, 98.8% over every operator.* 1607 killed, 20 survived, 4 timeouts, no mutant without coverage, 41 unviable, in 94 minutes. The 8 integrity warnings are listed in the console output and count as kills, as before.
- *99.8% on the `default` tier, unchanged.* Its three operators give 576 kills and the same single survivor (`NegateConditional` in `XcodeContainerLocator.swift`). The README badge keeps this number.
- *No tier moved.* The 27 new mutants come from the code added since 2026-10-08, #176 included; the drop over every operator is 7 more survivors among the operators outside `default`. The 20 survivors were not reviewed for equivalence, so this run gives the criteria nothing new.

**2026-10-19 — this repository's self-run, repeated after #180, and the two earlier ones corrected.** Only the entry `"."` of the corpus, with its arguments, at `1ad164d610`, with the tool built from that commit, Swift 6.4 and the Apple M4 Max of the earlier runs; the table under [Projects](#projects) still keeps the record run.

- *The 2026-10-08 and 2026-10-13 runs counted false kills.* Two tests failed under the load of fifteen workers, whatever the mutant: one waited a fixed 400 ms for a timeout escalation's kill, the other required a stop rule to end its process within 5 s. Each failure ended a mutant's run as a kill. Run against the commit before the fix, the `Configuration` folder's `RemoveSideEffects` mutants had 37 of their 80 kills credited to the first of them, removing a blank line from `ConfigurationFileWriter` among them; after fixing it, the second still credited 21 kills across five unrelated files. Both tests now wait for what they check, the full suite passes under load, and no test kills mutants in files it does not exercise.
- *1676 mutants, 87.3% over every operator.* 1416 killed, 208 survived, 11 timeouts, no mutant without coverage, 41 unviable, in 118 minutes. The integrity warnings fall from 8 to 2, both crashes without activation.
- *98.3% on the `default` tier.* Its three operators give 569 kills and 10 survivors: `NegateConditional` in `XcodeContainerLocator.swift` (two), `MutantExecutor.swift`, `XcodeProcessLauncher.swift` and `SandboxFactory.swift` (two), `LogicalOperatorReplacement` in `ActivationInstrumenter.swift`, `SandboxFactory.swift` and `CloneName.swift` (two). The README badge moves from 99.8% to this number.
- *No tier moved.* The drop is the false kills going away, not a change in the operators. The 208 survivors were not reviewed for equivalence, so this run gives the criteria nothing new.

**2026-12-29 — this repository's self-run, repeated after #282.** Only the entry `"."` of the corpus, with its arguments, at `05574dcac1`, with the tool built from that commit, Swift 6.4 and the Apple M4 Max of the earlier runs; the table under [Projects](#projects) still keeps the record run.

- *The tests skipped since #278 run inside a mutation run again.* Three tests of `IncompatibleMutantExecutor`'s queue and two of `ProcessRunner`'s deadline asserted on the real clock and failed under the load of fifteen workers, so #278 skipped them inside a mutation run; before that, on the run at `60dcb38c`, 187 of the 2107 kills were credited only to them. #282 drives them with explicit signals instead of sleeps and clock windows. In this run they are credited with 5 kills, all in `ProcessRunner.swift`, the file they exercise.
- *2206 mutants, 88.2% over every operator.* 1882 killed, 252 survived, 12 timeouts, 1 mutant without coverage, 59 unviable, in 57 minutes. One integrity warning, a crash without activation in `CommandLineParser.swift`.
- *98.3% on the `default` tier, unchanged.* Its three operators give 787 kills, 1 timeout and 14 survivors: `NegateConditional` in `XcodeContainerLocator.swift` (two), `MutantExecutor.swift` (two), `XcodeProcessLauncher.swift`, `SandboxFactory.swift` and `ResultParser.swift`, `LogicalOperatorReplacement` in `ActivationInstrumenter.swift`, `BaselineProbe.swift`, `MutantExecutor.swift`, `SandboxFactory.swift` and `CloneName.swift` (two), `SwapTernary` in `ProjectDetector.swift`. The README badge keeps this number.
- *No tier moved.* The 530 new mutants come from the code added since 2026-10-19. The 252 survivors were not reviewed for equivalence, so this run gives the criteria nothing new.
