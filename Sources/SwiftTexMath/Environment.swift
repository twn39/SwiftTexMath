import SwiftUI
import SwiftTexMathCore

/// Typesetting style for ``Math`` views.
public enum TypesettingStyle: Sendable, Hashable {
    case display
    case text

    var mathStyle: MathStyle {
        switch self {
        case .display: return .display
        case .text: return .text
        }
    }
}

/// Rendering mode for ``Math`` views.
public enum RenderingMode: Sendable, Hashable {
    case monochrome
    case multicolor(base: Color)

    public static let multicolor = RenderingMode.multicolor(base: .primary)
}

/// VoiceOver / accessibility label strategy for ``Math`` and ``MathLabel``.
public enum MathAccessibilityMode: Sendable, Hashable {
    /// Expose the raw LaTeX source string (default).
    case latexSource
    /// Expose extracted plain text from ``DisplayList/accessibilityPlainText``.
    case plainText
    /// Expose a caller-supplied descriptive label.
    case custom(String)
}

extension EnvironmentValues {
    @Entry public var mathFont: MathFont = MathFont(name: .latinModern, size: 20)
    @Entry public var mathTypesettingStyle: TypesettingStyle = .display
    @Entry public var mathRenderingMode: RenderingMode = .monochrome
    /// Optional PostScript font name used when the math font lacks a glyph (CJK / emoji).
    @Entry public var mathTextFallbackFontName: String? = nil
    /// Font metrics provider used by ``Math`` layout/draw (defaults to ``FontRegistry/shared``).
    @Entry public var mathFonts: any FontProviding = FontRegistry.shared
    /// Predefined cross-parse user macros applied when parsing ``Math`` views.
    @Entry public var mathUserMacros: [String: MathParser.UserMacro] = [:]
    /// When true, ``Math`` scales `mathFont.size` with SwiftUI Dynamic Type (relative to `.body`).
    @Entry public var mathDynamicTypeEnabled: Bool = false
    /// Accessibility label strategy used by ``Math``.
    @Entry public var mathAccessibilityMode: MathAccessibilityMode = .latexSource
}

extension View {
    public func mathFont(_ font: MathFont) -> some View {
        environment(\.mathFont, font)
    }

    public func mathTypesettingStyle(_ style: TypesettingStyle) -> some View {
        environment(\.mathTypesettingStyle, style)
    }

    public func mathRenderingMode(_ mode: RenderingMode) -> some View {
        environment(\.mathRenderingMode, mode)
    }

    public func mathFonts(_ fonts: any FontProviding) -> some View {
        environment(\.mathFonts, fonts)
    }

    public func mathTextFallbackFont(_ name: String?) -> some View {
        environment(\.mathTextFallbackFontName, name)
    }

    public func mathUserMacros(_ macros: [String: MathParser.UserMacro]) -> some View {
        environment(\.mathUserMacros, macros)
    }

    public func mathDynamicType(_ enabled: Bool = true) -> some View {
        environment(\.mathDynamicTypeEnabled, enabled)
    }

    public func mathAccessibilityMode(_ mode: MathAccessibilityMode) -> some View {
        environment(\.mathAccessibilityMode, mode)
    }
}
