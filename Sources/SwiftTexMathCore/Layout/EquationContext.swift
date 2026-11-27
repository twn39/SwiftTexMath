import Foundation
import os

/// Shared equation context for numbering and cross-referencing across multiple formulas.
///
/// Use `EquationContext` to share continuous equation numbering and resolve `\label` / `\ref` / `\eqref`
/// cross-references across multiple independent `MathRenderer` or `Typesetter` calls in a document.
public final class EquationContext: Sendable, Hashable {
    private struct State: Sendable {
        var nextEquationNumber: Int
        var numberPrefix: String
        var numberFormatter: (@Sendable (Int) -> String)?
    }

    private let state: OSAllocatedUnfairLock<State>
    public let labelMap: EquationLabelMap

    public var nextEquationNumber: Int {
        get { state.withLock { $0.nextEquationNumber } }
        set { state.withLock { $0.nextEquationNumber = max(1, newValue) } }
    }

    public var numberPrefix: String {
        get { state.withLock { $0.numberPrefix } }
        set { state.withLock { $0.numberPrefix = newValue } }
    }

    public var numberFormatter: (@Sendable (Int) -> String)? {
        get { state.withLock { $0.numberFormatter } }
        set { state.withLock { $0.numberFormatter = newValue } }
    }

    public init(
        startNumber: Int = 1,
        numberPrefix: String = "",
        numberFormatter: (@Sendable (Int) -> String)? = nil
    ) {
        self.state = OSAllocatedUnfairLock(
            initialState: State(
                nextEquationNumber: max(1, startNumber),
                numberPrefix: numberPrefix,
                numberFormatter: numberFormatter
            )
        )
        self.labelMap = EquationLabelMap()
    }

    public func takeNextNumber() -> Int {
        state.withLock { s in
            let val = s.nextEquationNumber
            s.nextEquationNumber += 1
            return val
        }
    }

    public func formatNumber(_ value: Int) -> String {
        let (custom, prefix) = state.withLock { ($0.numberFormatter, $0.numberPrefix) }
        if let custom {
            return custom(value)
        }
        if !prefix.isEmpty {
            return "\(prefix)\(value)"
        }
        return String(value)
    }

    public func reset(to startNumber: Int = 1) {
        state.withLock { $0.nextEquationNumber = max(1, startNumber) }
    }

    public func bindLabel(_ name: String, to marker: String) {
        labelMap.bind(name, to: marker)
    }

    public func displayText(for name: String, parenthesize: Bool) -> String {
        labelMap.displayText(for: name, parenthesize: parenthesize)
    }

    public static func == (lhs: EquationContext, rhs: EquationContext) -> Bool {
        lhs === rhs
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}
