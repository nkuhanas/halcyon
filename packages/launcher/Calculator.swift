import Foundation

/// A small recursive-descent evaluator. It never uses `NSExpression`, which can
/// call arbitrary methods and raises Objective-C exceptions on malformed input.
///
/// Precedence, lowest first: `+ -`, then `* / %`, then unary `- +`, then `^`
/// (right-associative). So `-2^2` and `-(2)^2` are -4, and `2^3^2` is 512.
/// `%` is the truncating remainder.
package enum Calculator {
    private enum Token: Equatable { case number(Double), name(String), symbol(Character) }

    private struct Parser {
        var tokens: [Token]
        var index = 0
        var depth = 0
        var operation = false

        mutating func peek() -> Token? { index < tokens.count ? tokens[index] : nil }
        mutating func take(_ symbol: Character) -> Bool {
            guard peek() == .symbol(symbol) else { return false }
            index += 1
            return true
        }

        mutating func expression() -> Double? {
            guard var value = term() else { return nil }
            while true {
                if take("+") { guard let rhs = term() else { return nil }; value += rhs }
                else if take("-") { guard let rhs = term() else { return nil }; value -= rhs }
                else { return value }
                operation = true
            }
        }

        mutating func term() -> Double? {
            guard var value = unary() else { return nil }
            while true {
                if take("*") { guard let rhs = unary() else { return nil }; value *= rhs }
                else if take("/") { guard let rhs = unary(), rhs != 0 else { return nil }; value /= rhs }
                else if take("%") { guard let rhs = unary(), rhs != 0 else { return nil }; value = value.truncatingRemainder(dividingBy: rhs) }
                else { return value }
                operation = true
            }
        }

        mutating func unary() -> Double? {
            depth += 1
            defer { depth -= 1 }
            guard depth <= 64 else { return nil }
            if take("-") { return unary().map { -$0 } }
            if take("+") { return unary() }
            guard let base = primary() else { return nil }
            guard take("^") else { return base }
            operation = true
            return unary().map { pow(base, $0) }
        }

        mutating func primary() -> Double? {
            depth += 1
            defer { depth -= 1 }
            guard depth <= 64, let token = peek() else { return nil }
            index += 1
            switch token {
            case .number(let value):
                return value
            case .symbol("("):
                guard let value = expression(), take(")") else { return nil }
                return value
            case .name("pi"): return Double.pi
            case .name("e"): return M_E
            case .name(let name):
                let functions: [String: (Double) -> Double] = [
                    "sqrt": { $0.squareRoot() }, "abs": { abs($0) }, "round": { $0.rounded() },
                    "floor": { $0.rounded(.down) }, "ceil": { $0.rounded(.up) }, "ln": { log($0) },
                    "log": { log10($0) }, "sin": { sin($0) }, "cos": { cos($0) }, "tan": { tan($0) },
                ]
                guard let function = functions[name], take("("), let value = expression(), take(")") else { return nil }
                operation = true
                return function(value)
            default:
                return nil
            }
        }
    }

    private static func tokens(_ text: String) -> [Token]? {
        var result: [Token] = []
        var chars = Array(text)[...]
        let symbols: [Character: Character] = ["+": "+", "-": "-", "−": "-", "*": "*", "×": "*", "/": "/",
                                               "÷": "/", "%": "%", "^": "^", "(": "(", ")": ")"]
        while let char = chars.first {
            if char.isWhitespace {
                chars = chars.dropFirst()
            } else if let symbol = symbols[char] {
                result.append(.symbol(symbol))
                chars = chars.dropFirst()
            } else if char.isASCII && (char.isNumber || char == ".") {
                let literal = chars.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
                guard let value = Double(String(literal)) else { return nil }
                result.append(.number(value))
                chars = chars.dropFirst(literal.count)
            } else if char.isASCII && char.isLetter {
                let name = chars.prefix { $0.isASCII && $0.isLetter }
                result.append(.name(String(name).lowercased()))
                chars = chars.dropFirst(name.count)
            } else {
                return nil
            }
        }
        return result
    }

    /// A value only for a full expression with an operator or a function call.
    package static func evaluate(_ text: String) -> Double? {
        guard text.count <= 256, let tokens = tokens(text) else { return nil }
        var parser = Parser(tokens: tokens)
        guard let value = parser.expression(), parser.index == tokens.count, parser.operation, value.isFinite
        else { return nil }
        return value
    }

    package static func format(_ value: Double) -> String {
        guard value != 0, value.isFinite else { return value.isFinite ? "0" : String(value) }
        func trim(_ digits: String) -> String {
            guard digits.contains(".") else { return digits }
            var text = digits
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
            return text
        }
        let magnitude = abs(value)
        let text: String
        if magnitude >= 1e-6 && magnitude < 1e15 {
            let exponent = Int(floor(log10(magnitude)))
            // Above 12 integer digits, round away the digits past the twelfth.
            let scale = pow(10, Double(exponent - 11))
            text = trim(String(format: "%.\(max(11 - exponent, 0))f", exponent > 11 ? (value / scale).rounded() * scale : value))
        } else {
            let parts = String(format: "%.11e", value).split(separator: "e")
            text = trim(String(parts[0])) + "e" + parts[1]
        }
        return text == "-0" ? "0" : text
    }
}
