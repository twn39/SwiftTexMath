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

/// Box so SwiftUI environment can store an existential `FontProviding`.
private struct MathFontsBox: @unchecked Sendable {
    var fonts: any FontProviding
}

private enum MathFontsKey: EnvironmentKey {
    static let defaultValue = MathFontsBox(fonts: FontRegistry.shared)
}

extension EnvironmentValues {
    @Entry public var mathFont: MathFont = MathFont(name: .latinModern, size: 20)
    @Entry public var mathTypesettingStyle: TypesettingStyle = .display
    @Entry public var mathRenderingMode: RenderingMode = .monochrome
    /// Optional PostScript font name used when the math font lacks a glyph (CJK / emoji).
    @Entry public var mathTextFallbackFontName: String? = nil

    /// Font metrics provider used by ``Math`` layout/draw (defaults to ``FontRegistry/shared``).
    public var mathFonts: any FontProviding {
        get { self[MathFontsKey.self].fonts }
        set { self[MathFontsKey.self] = MathFontsBox(fonts: newValue) }
    }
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
}
