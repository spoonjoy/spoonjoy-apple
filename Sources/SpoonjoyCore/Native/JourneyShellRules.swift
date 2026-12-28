import Foundation

/// Checks workflow and shell text for ways to retry, skip or soften journeys: xcodebuild retry flags,
/// loops that re-run xcodebuild or a script, `cmd || cmd` re-runs, `||` after a test command, `set +e`,
/// `if`/`!` conditions and `&&` lists that swallow a test command's failure, `xargs` re-runs, retry
/// wrappers, `continue-on-error`, and test selection that drops journeys. The check is lexical.
struct JourneyShellRuleScanner {
    static let allowedTestTargets: Set<String> = ["SpoonjoyJourneys", "SpoonjoyShoppingUITests", "SpoonjoyDuoJourneys", "SpoonjoyParityJourneys", "SpoonjoySiriJourneys", "SpoonjoySelfHostedJourneys", "SpoonjoyTwoPhonesJourneys", "SpoonjoyWindowJourneys", "SpoonjoyMacJourneys"]
    static let loopKeywords: Set<String> = ["for", "while", "until"]
    static let neutralCommands: Set<String> = ["", "[[", "[", "test", "{", "(", "!", "true", "false"]

    struct LogicalLine {
        let line: Int
        let text: String
    }

    struct Loop {
        let line: Int
        var reported = false
    }

    let fileName: String
    let source: String

    func scan() -> [JourneyRuleViolation] {
        var violations: [JourneyRuleViolation] = []
        var loops: [Loop] = []
        for logical in Self.logicalLines(in: source) {
            violations += lineViolations(logical)
            for command in Self.commands(in: logical.text) {
                var words = command.split(whereSeparator: \.isWhitespace).map(String.init)
                let first = words.first ?? ""
                if Self.loopKeywords.contains(first) {
                    loops.append(Loop(line: logical.line))
                    // `while`/`until` run their condition on every pass; a `for` list is only data.
                    words = first == "for" ? [] : Array(words.dropFirst())
                } else if first == "done" {
                    _ = loops.popLast()
                }
                if let index = loops.indices.last, !loops[index].reported, let runner = Self.runner(words, anyWord: true) {
                    loops[index].reported = true
                    violations.append(violation(loops[index].line, .noRetryConfig, "a shell loop re-runs `\(runner)`; flaky is failing"))
                }
            }
        }
        // A loop is reported when its body runs a test command, after that line's own findings; order by line.
        return violations.enumerated()
            .sorted { ($0.element.line, $0.offset) < ($1.element.line, $1.offset) }
            .map(\.element)
    }

    private func lineViolations(_ logical: LogicalLine) -> [JourneyRuleViolation] {
        let text = logical.text
        var found = JourneyHouseRules.retryWorkflowFlags.filter { text.contains($0) }.map { flag in
            violation(logical.line, .noRetryConfig, "`\(flag)` retries or repeats tests; flaky is failing")
        }
        let runsTests = Self.commands(in: text).contains { Self.runner(Self.words($0), anyWord: true) != nil }
        if text.components(separatedBy: "xcodebuild").count > 2 || Self.hasRepeatedAlternative(text) {
            found.append(violation(logical.line, .noRetryConfig, "a command is re-run after it fails; flaky is failing"))
        } else if runsTests && text.contains("||") {
            found.append(violation(logical.line, .noSkippedJourneys, "`||` on a line that runs tests hides their failure"))
        }
        if Self.commands(in: text).contains(where: Self.conditionRunsTests) {
            found.append(violation(logical.line, .noSkippedJourneys, "a test command used as an `if` or `!` condition cannot fail the step"))
        }
        if Self.runsTestsBeforeAnd(text) {
            found.append(violation(logical.line, .noSkippedJourneys, "`&&` after a test command stops its failure from failing the step"))
        }
        if let runner = Self.commands(in: text).lazy.compactMap(Self.xargsRunner).first {
            found.append(violation(logical.line, .noRetryConfig, "`xargs` re-runs `\(runner)`; flaky is failing"))
        }
        if Self.commands(in: text).contains(where: Self.disablesErrexit) {
            found.append(violation(logical.line, .noSkippedJourneys, "`set +e` lets a failing journey command pass"))
        }
        if Self.hasRetryWrapper(text) {
            found.append(violation(logical.line, .noRetryConfig, "a retry wrapper re-runs a failing step; flaky is failing"))
        }
        if let value = Self.value(ofKey: "continue-on-error", in: text), value != "false" {
            found.append(violation(logical.line, .noSkippedJourneys, "`continue-on-error: \(value)` lets a failing journey pass"))
        }
        if text.contains("-skip-testing") || text.contains("-skip-test-configuration") {
            found.append(violation(logical.line, .noSkippedJourneys, "test skipping drops journeys; select whole test targets only"))
        }
        for target in Self.onlyTestingTargets(in: text) where !Self.allowedTestTargets.contains(target) {
            found.append(violation(logical.line, .noSkippedJourneys, "`-only-testing:\(target)` runs part of a target; select SpoonjoyJourneys, SpoonjoyShoppingUITests, SpoonjoyDuoJourneys, SpoonjoyParityJourneys, SpoonjoySiriJourneys, SpoonjoySelfHostedJourneys, SpoonjoyTwoPhonesJourneys, SpoonjoyWindowJourneys or SpoonjoyMacJourneys whole"))
        }
        return found
    }

    private func violation(_ line: Int, _ rule: JourneyRuleID, _ message: String) -> JourneyRuleViolation {
        JourneyRuleViolation(file: fileName, line: line, rule: rule, message: message)
    }

    /// Joins backslash continuations and drops comments, keeping the first physical line number.
    static func logicalLines(in source: String) -> [LogicalLine] {
        var result: [LogicalLine] = []
        var pending: (line: Int, text: String)?
        for (index, raw) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = stripComment(String(raw))
            let start = pending?.line ?? index + 1
            let joined = (pending?.text ?? "") + line
            if joined.hasSuffix("\\") {
                pending = (start, String(joined.dropLast()) + " ")
            } else {
                pending = nil
                result.append(LogicalLine(line: start, text: joined))
            }
        }
        return result
    }

    static func stripComment(_ line: String) -> String {
        var previous: Character = " "
        for (offset, character) in line.enumerated() {
            if character == "#" && previous.isWhitespace {
                return String(line.prefix(offset))
            }
            previous = character
        }
        return line
    }

    /// Splits a logical line into shell commands, dropping YAML `run:` prefixes and shell keywords that
    /// introduce a command (`do`, `then`, `else`).
    static func commands(in text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: ";&|")).map { segment in
            var command = segment.trimmingCharacters(in: .whitespaces)
            for prefix in ["- run:", "run:", "do ", "then ", "else "] where command.hasPrefix(prefix) {
                command = String(command.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
            return command
        }
    }

    static let launchers: Set<String> = ["bash", "sh", "zsh", "xcrun", "exec", "env", "time", "command"]
    static let wordDecoration = CharacterSet(charactersIn: "\"'()$`{}")

    static func words(_ command: String) -> [String] {
        command.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// `if cmd`, `elif cmd` or `! cmd` where cmd builds or runs tests: bash suspends `errexit` for a
    /// condition, so its failure only picks a branch. A `[[`/`[`/`test` condition is not a test command.
    static func conditionRunsTests(_ command: String) -> Bool {
        var words = words(command)
        guard let first = words.first, ["if", "elif", "!"].contains(first) else {
            return false
        }
        words = Array(words.drop { $0 == "if" || $0 == "elif" || $0 == "!" })
        guard let head = words.first, !["[[", "[", "test"].contains(head) else {
            return false
        }
        return runner(words, anyWord: true) != nil
    }

    /// `cmd && …` where cmd builds or runs tests: bash suspends `errexit` for every command in an `&&`
    /// list but the last, so a failing run no longer stops the step.
    static func runsTestsBeforeAnd(_ text: String) -> Bool {
        text.components(separatedBy: "&&").dropLast().contains { part in
            commands(in: part).contains { runner(words($0), anyWord: true) != nil }
        }
    }

    /// The test command an `xargs` invocation runs once per input (`seq 3 | xargs -I{} xcodebuild …`), or nil.
    static func xargsRunner(_ command: String) -> String? {
        let words = words(command)
        guard let index = words.firstIndex(of: "xargs") else {
            return nil
        }
        return runner(Array(words[(index + 1)...]), anyWord: true)
    }

    /// `set +e` (or `+o errexit`, or any `+…e…` flag group) turns off fail-fast for what follows.
    static func disablesErrexit(_ command: String) -> Bool {
        let words = words(command)
        return words.first == "set" && words.dropFirst().contains { $0 == "errexit" || ($0.hasPrefix("+") && $0.contains("e")) }
    }

    /// The word naming a command that builds or runs tests: xcodebuild, a `*.sh` script, or a command named
    /// for journeys, run directly or through a launcher such as `bash` or `xcrun`. Nil for anything else.
    /// With `anyWord`, xcodebuild or a `*.sh` anywhere in the command also counts, which catches
    /// `if xcodebuild …`, `( xcodebuild … )`, `$(xcodebuild …)` and `bash -c "xcodebuild …"`.
    static func runner(_ words: [String], anyWord: Bool = false) -> String? {
        let words = (words.first == "!" ? Array(words.dropFirst()) : words).map {
            $0.trimmingCharacters(in: wordDecoration)
        }
        let candidates = launchers.contains(words.first ?? "") ? Array(words.prefix(2)) : Array(words.prefix(1))
        let named = candidates.first { word in
            word.contains("xcodebuild") || word.hasSuffix(".sh") || word.lowercased().contains("journey")
        }
        return named ?? (anyWord ? words.first { $0.contains("xcodebuild") || $0.hasSuffix(".sh") } : nil)
    }

    /// `cmd … || cmd …`: the command after `||` starts the same way as the one before it.
    static func hasRepeatedAlternative(_ text: String) -> Bool {
        let parts = text.components(separatedBy: "||")
        return zip(parts, parts.dropFirst()).contains { left, right in
            let after = firstWord(right)
            return !neutralCommands.contains(after) && commands(in: left).map(firstWord).last == after
        }
    }

    static func firstWord(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
    }

    static func hasRetryWrapper(_ text: String) -> Bool {
        if let action = value(ofKey: "uses", in: text), action.lowercased().contains("retry") {
            return true
        }
        if value(ofKey: "max_attempts", in: text) != nil || value(ofKey: "max-attempts", in: text) != nil {
            return true
        }
        return commands(in: text).contains { firstWord($0).lowercased().contains("retry") }
    }

    /// The value of a YAML `key:` on this line (also `- key:`), trimmed; nil when the key is absent.
    static func value(ofKey key: String, in text: String) -> String? {
        var line = text.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("- ") {
            line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        guard line.hasPrefix(key + ":") else {
            return nil
        }
        return String(line.dropFirst(key.count + 1)).trimmingCharacters(in: .whitespaces)
    }

    static func onlyTestingTargets(in text: String) -> [String] {
        text.components(separatedBy: "-only-testing").dropFirst().map { rest in
            let value = rest.drop { $0 == ":" || $0 == " " || $0 == "=" }
            return String(value.prefix { !$0.isWhitespace && !"\\;&|)".contains($0) })
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
    }
}
