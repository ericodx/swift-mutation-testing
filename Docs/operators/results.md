| Operator | Tier by the criteria | Projects (≥ 10 mutants) | Median kill rate | Unviable | Equivalent (reviewed) | Cost per mutant |
|---|---|---|---|---|---|---|
| `ArithmeticOperatorReplacement` | experimental | 4 of 5 | 91.8% | 17.3% | 27.3% (33) | 1442 ms |
| `BooleanLiteralReplacement` | experimental | 5 of 5 | 77.4% | 8.3% | 27.9% (61) | 8447 ms |
| `CompoundAssignmentReplacement` | experimental | 3 of 4 | 80.0% | 32.3% | 0.0% (6) | 2151 ms |
| `LogicalOperatorReplacement` | conservative | 4 of 5 | 89.2% | 0.0% | 9.1% (33) | 2689 ms |
| `NegateConditional` | conservative | 5 of 5 | 98.4% | 0.0% | 8.1% (37) | 1595 ms |
| `RelationalOperatorReplacement` | experimental | 5 of 5 | 86.0% | 6.2% | 32.6% (86) | 3970 ms |
| `RemoveSideEffects` | experimental | 5 of 5 | 73.2% | 1.7% | 28.0% (82) | 11188 ms |
| `RemoveVoidFunctionBody` | conservative | 4 of 5 | 92.4% | 0.0% | 9.1% (11) | 4599 ms |
| `SwapRangeOperator` | experimental | 4 of 5 | 91.7% | 45.3% | 12.5% (8) | 3297 ms |
| `SwapSwitchCaseBodies` | conservative | 3 of 5 | 91.4% | 0.0% | 0.0% (22) | 7477 ms |
| `SwapTernary` | conservative | 4 of 5 | 97.1% | 0.0% | 7.1% (14) | 1042 ms |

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
