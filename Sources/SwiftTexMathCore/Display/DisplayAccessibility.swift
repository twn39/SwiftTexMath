import Foundation

extension DisplayList {
    /// Best-effort plain-text extraction for accessibility labels (not a spoken math tree).
    ///
    /// Concatenates glyph run text in tree order. Structural nodes (rules, empty boxes)
    /// contribute nothing. Prefer the original LaTeX string for screen readers when available.
    public var accessibilityPlainText: String {
        DisplayAccessibilityText.extract(from: self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension DisplayNode {
    /// See ``DisplayList/accessibilityPlainText``.
    public var accessibilityPlainText: String {
        DisplayAccessibilityText.extract(from: self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private enum DisplayAccessibilityText {
    static func extract(from list: DisplayList) -> String {
        var result = ""
        for child in list.children {
            result += extract(from: child)
        }
        return result
    }

    static func extract(from node: DisplayNode) -> String {
        switch node {
        case .list(let list):
            return extract(from: list)
        case .glyphs(let glyphs):
            return glyphs.text
        case .fraction(let fraction):
            return "(\(extract(from: fraction.numerator)))/(\(extract(from: fraction.denominator)))"
        case .radical(let radical):
            let body = extract(from: radical.radicand)
            if let degree = radical.degree {
                return "root(\(extract(from: degree)),\(body))"
            }
            return "sqrt(\(body))"
        case .line(let line):
            return extract(from: line.inner)
        case .largeOperator(let op):
            var result = op.nucleus.text
            if let upper = op.upperLimit {
                result += "^(\(extract(from: upper)))"
            }
            if let lower = op.lowerLimit {
                result += "_(\(extract(from: lower)))"
            }
            return result
        case .colored(let colored):
            return extract(from: colored.inner)
        case .rule:
            return ""
        case .box(let box):
            return box.drawChild ? extract(from: box.child) : ""
        case .stack(let stack):
            var result = ""
            if let over = stack.over {
                result += extract(from: over)
            }
            result += extract(from: stack.base)
            if let under = stack.under {
                result += extract(from: under)
            }
            return result
        }
    }
}
