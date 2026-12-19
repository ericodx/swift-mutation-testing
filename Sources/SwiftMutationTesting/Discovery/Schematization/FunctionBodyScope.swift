struct FunctionBodyScope: Sendable {
    let bodyStartOffset: Int
    let bodyEndOffset: Int
    let statementsStartOffset: Int
    let statementsEndOffset: Int
    var shape: FunctionBodyShape

    var replacementRange: Range<Int> { bodyStartOffset ..< bodyEndOffset }
    var statementsRange: Range<Int> { statementsStartOffset ..< statementsEndOffset }

    // A closure replaces only its statements, keeping braces and signature outside the switch.
    var includesBraces: Bool { bodyStartOffset < statementsStartOffset }
}
