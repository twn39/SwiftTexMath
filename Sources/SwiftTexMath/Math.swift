import SwiftUI
import SwiftTexMathCore

/// SwiftUI view that renders a LaTeX math expression or a pre-laid-out ``DisplayList``.
///
/// ```swift
/// Math("x = \\frac{-b \\pm \\sqrt{b^2-4ac}}{2a}")
///   .mathFont(MathFont(name: .latinModern, size: 24))
///   .mathTypesettingStyle(.display)
/// ```
public struct Math: View {
    private enum Source {
        case latex(String)
        case prelaidOut(DisplayList, String?)
    }

    @Environment(\.self) private var environment
    @Environment(\.mathFont) private var font
    @Environment(\.mathTypesettingStyle) private var typesettingStyle
    @Environment(\.mathRenderingMode) private var renderingMode
    @Environment(\.mathFonts) private var fonts
    @Environment(\.mathTextFallbackFontName) private var textFallbackFontName
    @Environment(\.mathUserMacros) private var userMacros
    @Environment(\.mathDynamicTypeEnabled) private var dynamicTypeEnabled
    @Environment(\.mathAccessibilityMode) private var accessibilityMode
    @ScaledMetric(relativeTo: .body) private var dynamicTypeScale: CGFloat = 1

    private let source: Source

    public init(_ latex: String) {
        self.source = .latex(latex)
    }

    /// Render an already laid-out display list (e.g. from ``MathRenderer/layoutDetailed(_:environment:)``
    /// with a shared ``EquationContext`` for sequential numbering).
    public init(display: DisplayList, accessibilityLabel: String? = nil) {
        self.source = .prelaidOut(display, accessibilityLabel)
    }

    private var effectiveFont: MathFont {
        guard dynamicTypeEnabled else { return font }
        return MathFont(name: font.name, size: max(1, font.size * dynamicTypeScale))
    }

    private var resolvedAccessibilityLabel: String {
        switch source {
        case .prelaidOut(let display, let explicit):
            if let explicit { return explicit }
            switch accessibilityMode {
            case .custom(let label):
                return label
            case .latexSource, .plainText:
                let plain = display.accessibilityPlainText
                return plain.isEmpty ? "Empty math" : plain
            }
        case .latex(let latex):
            switch accessibilityMode {
            case .latexSource:
                return latex.isEmpty ? "Empty math" : latex
            case .custom(let label):
                return label
            case .plainText:
                switch DisplayProvider.display(
                    for: latex,
                    font: effectiveFont,
                    style: typesettingStyle,
                    proposedWidth: 0,
                    fonts: fonts,
                    textFallbackFontName: textFallbackFontName,
                    userMacros: userMacros
                ) {
                case .success(let display):
                    let plain = display.accessibilityPlainText
                    return plain.isEmpty ? "Empty math" : plain
                case .failure(let error):
                    return error.message.isEmpty ? "Math parse error" : error.message
                }
            }
        }
    }

    private var resolvedForegroundCGColor: CGColor {
        let color: Color = {
            switch renderingMode {
            case .monochrome:
                return .primary
            case .multicolor(let base):
                return base
            }
        }()
        return color.resolve(in: environment).cgColor
    }

    public var body: some View {
        let renderFont = effectiveFont
        let prelaidOut: DisplayList? = {
            if case .prelaidOut(let d, _) = source { return d }
            return nil
        }()
        let latexText: String = {
            if case .latex(let s) = source { return s }
            return ""
        }()

        MathProposalLayout(
            latex: latexText,
            prelaidOutDisplay: prelaidOut,
            font: renderFont,
            style: typesettingStyle,
            fonts: fonts,
            textFallbackFontName: textFallbackFontName,
            userMacros: userMacros
        ) {
            Canvas { context, size in
                if let display = prelaidOut {
                    context.draw(
                        display,
                        in: CGRect(origin: .zero, size: size),
                        cgColor: resolvedForegroundCGColor,
                        fonts: fonts
                    )
                    return
                }
                switch DisplayProvider.display(
                    for: latexText,
                    font: renderFont,
                    style: typesettingStyle,
                    proposedWidth: size.width,
                    fonts: fonts,
                    textFallbackFontName: textFallbackFontName,
                    userMacros: userMacros
                ) {
                case .success(let display):
                    context.draw(
                        display,
                        in: CGRect(origin: .zero, size: size),
                        cgColor: resolvedForegroundCGColor,
                        fonts: fonts
                    )
                case .failure(let error):
                    context.draw(
                        Text(error.message.isEmpty ? "?\(error.code.rawValue)" : error.message),
                        at: CGPoint(x: size.width / 2, y: size.height / 2),
                        anchor: .center
                    )
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(resolvedAccessibilityLabel))
        .accessibilityAddTraits(.isStaticText)
    }
}

/// Feeds the parent's proposed width into Core typesetting so `maxWidth` wrapping works.
///
/// Reports ``VerticalAlignment/firstTextBaseline`` / ``lastTextBaseline`` from the
/// TeX box metrics (`ascent` from the top) so inline math aligns with surrounding `Text`.
private struct MathProposalLayout: Layout {
    struct Cache {
        var width: CGFloat = 1
        var height: CGFloat = 1
        /// Distance from the top of the math box to the math baseline (TeX ascent).
        var ascent: CGFloat = 0
        /// Distance from the math baseline to the bottom of the box (TeX descent).
        var descent: CGFloat = 0
        var measuredWidth: CGFloat?
    }

    let latex: String
    let prelaidOutDisplay: DisplayList?
    let font: MathFont
    let style: TypesettingStyle
    let fonts: any FontProviding
    let textFallbackFontName: String?
    let userMacros: [String: MathParser.UserMacro]

    func makeCache(subviews: Subviews) -> Cache {
        Cache()
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        updateCache(proposedWidth: proposal.width, cache: &cache)
        return CGSize(width: cache.width, height: cache.height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Cache
    ) {
        updateCache(proposedWidth: proposal.width, cache: &cache)
        guard let subview = subviews.first else { return }
        subview.place(
            at: bounds.origin,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }

    func explicitAlignment(
        of guide: VerticalAlignment,
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Cache
    ) -> CGFloat? {
        updateCache(proposedWidth: proposal.width, cache: &cache)
        // Prefer metrics from the laid-out height when the parent stretches us.
        let ascent: CGFloat
        if cache.height > 0.5, bounds.height > 0.5, abs(bounds.height - cache.height) > 0.5 {
            // Scale ascent if bounds differ from natural size (uncommon for fixedSize math).
            ascent = cache.ascent * (bounds.height / cache.height)
        } else {
            ascent = cache.ascent
        }
        switch guide {
        case .firstTextBaseline:
            return bounds.minY + ascent
        case .lastTextBaseline:
            // Single TeX box: one reference baseline; multi-line wrap still uses outer metrics.
            return bounds.minY + ascent
        default:
            return nil
        }
    }

    private func updateCache(proposedWidth: CGFloat?, cache: inout Cache) {
        if let display = prelaidOutDisplay {
            let ascent = max(display.ascent, 0)
            let descent = max(display.descent, 0)
            cache.ascent = ascent
            cache.descent = descent
            cache.width = max(display.width, 1)
            cache.height = max(ascent + descent, 1)
            cache.measuredWidth = proposedWidth ?? .infinity
            return
        }

        // SwiftUI Layout best practice: a nil proposal means "what is your ideal size?"
        // Pass .infinity so the TeX typesetter measures at unconstrained natural width
        // rather than forcing a zero-width line-break (the previous width = 0 behaviour).
        let width: CGFloat
        if let proposedWidth, proposedWidth.isFinite, proposedWidth > 0 {
            width = proposedWidth
        } else if let proposedWidth, proposedWidth.isInfinite {
            width = .infinity
        } else {
            // nil proposal → ideal/unconstrained measurement pass
            width = .infinity
        }
        if cache.measuredWidth == width, cache.height > 0.5 {
            return
        }
        cache.measuredWidth = width
        switch DisplayProvider.display(
            for: latex,
            font: font,
            style: style,
            proposedWidth: width,
            fonts: fonts,
            textFallbackFontName: textFallbackFontName,
            userMacros: userMacros
        ) {
        case .success(let display):
            let ascent = max(display.ascent, 0)
            let descent = max(display.descent, 0)
            cache.ascent = ascent
            cache.descent = descent
            cache.width = max(display.width, 1)
            cache.height = max(ascent + descent, 1)
        case .failure:
            // Keep a readable error footprint for layout; approximate body baseline.
            let fallbackAscent = max(font.size * 0.8, 12)
            cache.ascent = fallbackAscent
            cache.descent = max(font.size * 0.2, 4)
            cache.width = 120
            cache.height = 24
        }
    }
}
extension GraphicsContext {
    fileprivate func draw(
        _ display: DisplayList,
        in rect: CGRect,
        cgColor: CGColor,
        fonts: any FontProviding
    ) {
        withCGContext { cg in
            cg.saveGState()
            // SwiftUI Canvas is y-down; math display is y-up with baseline origin.
            // The Canvas clips to `rect` by default. For multi-line wrapped formulas,
            // lines below the first have negative y in math-coords → positive y after
            // the flip → beyond rect.maxY → clipped. Reset clip to the full display
            // bounding box so all lines are visible.
            let totalHeight = display.ascent + display.descent
            cg.resetClip()
            cg.clip(to: CGRect(
                x: rect.minX,
                y: rect.minY,
                width: max(rect.width, display.width),
                height: max(rect.height, totalHeight)
            ))
            cg.translateBy(x: rect.minX, y: rect.minY + display.ascent)
            cg.scaleBy(x: 1, y: -1)
            cg.draw(display, at: .zero, foregroundColor: cgColor, fonts: fonts)
            cg.restoreGState()
        }
    }
}
