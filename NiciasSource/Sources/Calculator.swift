import Foundation

/// Built-in calculator for the main palette.
///
/// Supports + - * / ^ (or **), parentheses, unary signs, postfix % / !, binary % (modulo
/// when followed by an operand), implicit multiplication such as `2(3+4)` / `2pi`,
/// constants pi / π / e / tau, and common math functions (sqrt, sin, cos, log, min, max…).
enum Calculator {
    private enum CalcError: Error {
        case invalid
    }

    private enum Token: Equatable {
        case number(Double)
        case identifier(String)
        case plus, minus, star, slash, caret, percent, bang, lparen, rparen, comma
    }

    // MARK: Public entry points

    /// True when the palette input looks like a calculation rather than a search phrase.
    /// Plain words and bare numbers are deliberately left for workflows / web search;
    /// incomplete arithmetic such as `1+` still counts as math so it does not fire a
    /// fallback lookup workflow while typing.
    static func looksLikeMath(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let forced = trimmed.hasPrefix("=")
        let normalized = normalizedExpression(trimmed)
        guard !normalized.isEmpty else { return false }
        if forced { return true }
        guard normalized.unicodeScalars.contains(where: { $0.value >= 48 && $0.value <= 57 }) else {
            return false
        }
        guard let tokens = try? tokenize(normalized), !tokens.isEmpty else { return false }
        var hasSignal = false
        var hasIdentifier = false
        for token in tokens {
            switch token {
            case .plus, .minus, .star, .slash, .caret, .percent, .bang, .lparen, .rparen:
                hasSignal = true
            case .identifier(let name):
                guard Self.knownIdentifiers.contains(name) else { return false }
                hasSignal = true
                hasIdentifier = true
            case .number, .comma:
                break
            }
        }
        return hasSignal && (!hasIdentifier || hasSignal)
    }

    private static let knownIdentifiers: Set<String> = [
        "pi", "π", "e", "tau", "τ",
        "sqrt", "cbrt", "abs", "sin", "cos", "tan", "asin", "acos", "atan", "atan2",
        "sinh", "cosh", "tanh", "ln", "log", "log10", "log2", "exp",
        "floor", "ceil", "trunc", "sign", "round", "pow", "hypot", "mod", "min", "max"
    ]

    /// Evaluates the input and returns a display-ready number, or nil if it is not a
    /// valid finite calculation.
    static func result(for raw: String) -> String? {
        guard let value = evaluate(raw) else { return nil }
        return format(value)
    }

    /// Human-readable expression shown in the calculator row (drops a leading "=").
    static func displayExpression(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("=") {
            let rest = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            return rest.isEmpty ? trimmed : rest
        }
        return trimmed
    }

    /// Evaluates the raw input as a Double. Returns nil for syntax errors, unknown
    /// identifiers/functions, division by zero, and non-finite/domain-invalid results.
    static func evaluate(_ raw: String) -> Double? {
        let normalized = normalizedExpression(raw)
        guard !normalized.isEmpty, normalized.count <= 320 else { return nil }
        do {
            let tokens = try tokenize(normalized)
            guard !tokens.isEmpty else { return nil }
            var parser = Parser(tokens: tokens)
            let value = try parser.parseExpression()
            try parser.expectEnd()
            guard value.isFinite else { return nil }
            return value
        } catch {
            return nil
        }
    }

    static func format(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        var normalized = value
        if abs(normalized) < 1e-15 { normalized = 0 }
        if normalized == 0 { return "0" }
        let absValue = abs(normalized)
        let rounded = normalized.rounded()
        if rounded != 0, abs(rounded) < 1e15, abs(normalized - rounded) <= abs(rounded) * 1e-10 {
            return String(format: "%.0f", rounded)
        }
        if absValue >= 1e15 || absValue < 1e-9 {
            return String(format: "%.12g", normalized)
        }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.maximumSignificantDigits = 12
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 12
        if let text = formatter.string(from: NSNumber(value: normalized)) {
            return text
        }
        return String(format: "%.12g", normalized)
    }

    // MARK: Normalization / tokenizer

    private static func normalizedExpression(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("=") {
            text = String(text.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        text = text.precomposedStringWithCompatibilityMapping
        let replacements: [(String, String)] = [
            ("×", "*"), ("÷", "/"), ("−", "-"), ("–", "-"), ("—", "-"),
            ("**", "^"), ("（", "("), ("）", ")"), ("，", ","), ("％", "%"), ("！", "!")
        ]
        for (from, to) in replacements {
            text = text.replacingOccurrences(of: from, with: to)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isDigit(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return false }
        return scalar.value >= 48 && scalar.value <= 57
    }

    private static func tokenize(_ input: String) throws -> [Token] {
        let chars = Array(input)
        var tokens: [Token] = []
        var index = 0
        while index < chars.count {
            let ch = chars[index]
            if ch.isWhitespace {
                index += 1
                continue
            }
            if isDigit(ch) || (ch == "." && index + 1 < chars.count && isDigit(chars[index + 1])) {
                var end = index
                var sawDot = false
                while end < chars.count {
                    let c = chars[end]
                    if isDigit(c) {
                        end += 1
                    } else if c == "." && !sawDot {
                        sawDot = true
                        end += 1
                    } else {
                        break
                    }
                }
                if end < chars.count && (chars[end] == "e" || chars[end] == "E") {
                    var expEnd = end + 1
                    if expEnd < chars.count && (chars[expEnd] == "+" || chars[expEnd] == "-") {
                        expEnd += 1
                    }
                    var exponentDigits = 0
                    while expEnd < chars.count && isDigit(chars[expEnd]) {
                        exponentDigits += 1
                        expEnd += 1
                    }
                    if exponentDigits > 0 { end = expEnd }
                }
                let text = String(chars[index..<end])
                guard let number = Double(text), number.isFinite else { throw CalcError.invalid }
                tokens.append(.number(number))
                index = end
                continue
            }
            if ch.isLetter || ch == "_" || ch == "π" {
                var end = index
                while end < chars.count {
                    let c = chars[end]
                    if c.isLetter || c == "_" || c == "π" || isDigit(c) {
                        end += 1
                    } else {
                        break
                    }
                }
                tokens.append(.identifier(String(chars[index..<end]).lowercased()))
                index = end
                continue
            }
            switch ch {
            case "+": tokens.append(.plus)
            case "-": tokens.append(.minus)
            case "*": tokens.append(.star)
            case "/": tokens.append(.slash)
            case "^": tokens.append(.caret)
            case "%": tokens.append(.percent)
            case "!": tokens.append(.bang)
            case "(": tokens.append(.lparen)
            case ")": tokens.append(.rparen)
            case ",": tokens.append(.comma)
            default: throw CalcError.invalid
            }
            index += 1
        }
        return tokens
    }

    // MARK: Recursive-descent parser

    private struct Parser {
        let tokens: [Token]
        var index = 0
        var depth = 0

        init(tokens: [Token]) {
            self.tokens = tokens
        }

        private func peek() -> Token? {
            index < tokens.count ? tokens[index] : nil
        }

        private mutating func match(_ token: Token) -> Bool {
            if peek() == token {
                index += 1
                return true
            }
            return false
        }

        mutating func expectEnd() throws {
            guard index == tokens.count else { throw CalcError.invalid }
        }

        mutating func parseExpression() throws -> Double {
            var value = try parseTerm()
            while true {
                if match(.plus) {
                    value += try parseTerm()
                } else if match(.minus) {
                    value -= try parseTerm()
                } else {
                    break
                }
            }
            return value
        }

        private mutating func parseTerm() throws -> Double {
            var value = try parseUnary()
            while let token = peek() {
                switch token {
                case .star:
                    index += 1
                    value *= try parseUnary()
                case .slash:
                    index += 1
                    let rhs = try parseUnary()
                    guard rhs != 0 else { throw CalcError.invalid }
                    value /= rhs
                case .percent:
                    if percentIsBinaryModulo() {
                        index += 1
                        let rhs = try parseUnary()
                        guard rhs != 0 else { throw CalcError.invalid }
                        value = value.truncatingRemainder(dividingBy: rhs)
                    } else {
                        return value
                    }
                case .number, .identifier, .lparen:
                    // Implicit multiplication: 2(3+4), 2pi, 2sin(pi/2)…
                    value *= try parseUnary()
                default:
                    return value
                }
            }
            return value
        }

        private mutating func parseUnary() throws -> Double {
            if match(.plus) { return try parseUnary() }
            if match(.minus) { return -(try parseUnary()) }
            return try parsePower()
        }

        private mutating func parsePower() throws -> Double {
            let base = try parsePostfix()
            if match(.caret) {
                let exponent = try parseUnary()
                let value = Foundation.pow(base, exponent)
                guard value.isFinite else { throw CalcError.invalid }
                return value
            }
            return base
        }

        private mutating func parsePostfix() throws -> Double {
            var value = try parsePrimary()
            while let token = peek() {
                if token == .percent && !percentIsBinaryModulo() {
                    index += 1
                    value /= 100
                } else if token == .bang {
                    index += 1
                    value = try Self.factorial(value)
                } else {
                    break
                }
            }
            return value
        }

        private mutating func parsePrimary() throws -> Double {
            guard let token = peek() else { throw CalcError.invalid }
            switch token {
            case .number(let value):
                index += 1
                return value
            case .identifier(let name):
                index += 1
                if match(.lparen) {
                    var args: [Double] = []
                    if !match(.rparen) {
                        while true {
                            args.append(try parseExpression())
                            if match(.comma) { continue }
                            guard match(.rparen) else { throw CalcError.invalid }
                            break
                        }
                    }
                    return try Self.evaluateFunction(name, args: args)
                }
                switch name {
                case "pi", "π": return Double.pi
                case "e": return 2.718281828459045
                case "tau", "τ": return Double.pi * 2
                default: throw CalcError.invalid
                }
            case .lparen:
                index += 1
                depth += 1
                guard depth <= 128 else { throw CalcError.invalid }
                let value = try parseExpression()
                depth -= 1
                guard match(.rparen) else { throw CalcError.invalid }
                return value
            default:
                throw CalcError.invalid
            }
        }

        private func percentIsBinaryModulo() -> Bool {
            guard index < tokens.count, tokens[index] == .percent, index + 1 < tokens.count else {
                return false
            }
            switch tokens[index + 1] {
            case .number, .identifier, .lparen:
                return true
            default:
                return false
            }
        }

        private static func factorial(_ value: Double) throws -> Double {
            guard value >= 0, value <= 170, value == value.rounded() else { throw CalcError.invalid }
            let n = Int(value)
            if n <= 1 { return 1 }
            var result = 1.0
            for i in 2...n {
                result *= Double(i)
            }
            return result
        }

        private static func evaluateFunction(_ name: String, args: [Double]) throws -> Double {
            func need(_ count: Int) throws {
                guard args.count == count else { throw CalcError.invalid }
            }
            switch name {
            case "sqrt":
                try need(1)
                return Foundation.sqrt(args[0])
            case "cbrt":
                try need(1)
                return Foundation.cbrt(args[0])
            case "abs":
                try need(1)
                return Swift.abs(args[0])
            case "sin":
                try need(1)
                return Foundation.sin(args[0])
            case "cos":
                try need(1)
                return Foundation.cos(args[0])
            case "tan":
                try need(1)
                return Foundation.tan(args[0])
            case "asin":
                try need(1)
                return Foundation.asin(args[0])
            case "acos":
                try need(1)
                return Foundation.acos(args[0])
            case "atan":
                try need(1)
                return Foundation.atan(args[0])
            case "atan2":
                try need(2)
                return Foundation.atan2(args[0], args[1])
            case "sinh":
                try need(1)
                return Foundation.sinh(args[0])
            case "cosh":
                try need(1)
                return Foundation.cosh(args[0])
            case "tanh":
                try need(1)
                return Foundation.tanh(args[0])
            case "ln":
                try need(1)
                return Foundation.log(args[0])
            case "log10":
                try need(1)
                return Foundation.log10(args[0])
            case "log2":
                try need(1)
                return Foundation.log2(args[0])
            case "log":
                if args.count == 1 { return Foundation.log10(args[0]) }
                try need(2)
                return Foundation.log(args[0]) / Foundation.log(args[1])
            case "exp":
                try need(1)
                return Foundation.exp(args[0])
            case "floor":
                try need(1)
                return Foundation.floor(args[0])
            case "ceil":
                try need(1)
                return Foundation.ceil(args[0])
            case "trunc":
                try need(1)
                return Foundation.trunc(args[0])
            case "sign":
                try need(1)
                return args[0] > 0 ? 1 : (args[0] < 0 ? -1 : 0)
            case "round":
                if args.count == 1 { return args[0].rounded() }
                try need(2)
                let factor = Foundation.pow(10.0, args[1])
                return (args[0] * factor).rounded() / factor
            case "pow":
                try need(2)
                return Foundation.pow(args[0], args[1])
            case "hypot":
                try need(2)
                return Foundation.hypot(args[0], args[1])
            case "mod":
                try need(2)
                guard args[1] != 0 else { throw CalcError.invalid }
                return args[0].truncatingRemainder(dividingBy: args[1])
            case "min":
                guard args.count >= 2, let minimum = args.min() else { throw CalcError.invalid }
                return minimum
            case "max":
                guard args.count >= 2, let maximum = args.max() else { throw CalcError.invalid }
                return maximum
            default:
                throw CalcError.invalid
            }
        }
    }
}
