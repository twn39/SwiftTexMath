import CoreGraphics
import Foundation
import SwiftTexMathCore

#if canImport(UIKit) && !os(watchOS)
import UIKit
#elseif canImport(AppKit) && !targetEnvironment(macCatalyst)
import AppKit
#endif

/// Horizontal alignment of math content inside ``MathLabel``.
public enum MathLabelAlignment: Sendable, Hashable {
    case left
    case center
    case right
}

#if (canImport(UIKit) && !os(watchOS)) || (canImport(AppKit) && !targetEnvironment(macCatalyst))

#if canImport(UIKit) && !os(watchOS)
public typealias MathLabelView = UIView
public typealias MathLabelColor = UIColor
#elseif canImport(AppKit)
public typealias MathLabelView = NSView
public typealias MathLabelColor = NSColor
#endif

/// UIKit / AppKit host that typesets LaTeX with ``MathRenderer`` (parity with iosMath `MTMathUILabel`).
///
/// ```swift
/// let label = MathLabel()
/// label.latex = #"E = mc^2"#
/// label.mathFont = MathFont(name: .latinModern, size: 24)
/// label.preferredMaxLayoutWidth = 280
/// ```
@MainActor
open class MathLabel: MathLabelView {
    public var latex: String = "" {
        didSet { invalidateMath() }
    }

    public var mathFont: MathFont = MathFont(name: .latinModern, size: 20) {
        didSet { invalidateMath() }
    }

    public var typesettingStyle: TypesettingStyle = .display {
        didSet { invalidateMath() }
    }

    public var textColor: MathLabelColor = {
        #if canImport(UIKit) && !os(watchOS)
        .label
        #else
        .labelColor
        #endif
    }() {
        didSet { setNeedsDisplayPlatform() }
    }

    public var contentInsets: NSDirectionalEdgeInsets = .init(top: 0, leading: 0, bottom: 0, trailing: 0) {
        didSet {
            invalidateIntrinsicContentSizePlatform()
            setNeedsDisplayPlatform()
        }
    }

    public var textAlignment: MathLabelAlignment = .left {
        didSet { setNeedsDisplayPlatform() }
    }

    /// Soft wrap width hint (0 = use bounds width when laid out).
    public var preferredMaxLayoutWidth: CGFloat = 0 {
        didSet { invalidateMath() }
    }

    public var displayErrorInline: Bool = true {
        didSet { setNeedsDisplayPlatform() }
    }

    public var fonts: any FontProviding = FontRegistry.shared {
        didSet { invalidateMath() }
    }

    public var textFallbackFontName: String? {
        didSet { invalidateMath() }
    }

    public var userMacros: [String: MathParser.UserMacro] = [:] {
        didSet { invalidateMath() }
    }

    public var accessibilityMode: MathAccessibilityMode = .latexSource {
        didSet { updateAccessibilityLabel() }
    }

    #if canImport(UIKit) && !os(watchOS)
    /// When true, scales `mathFont.size` with Dynamic Type (`UIFontMetrics`).
    public var adjustsFontForContentSizeCategory: Bool = false {
        didSet { invalidateMath() }
    }
    #endif

    public private(set) var parseError: ParseError?
    public private(set) var displayList: DisplayList?

    /// When true (default), the context menu / edit menu includes “Copy LaTeX”.
    public var allowsCopyingLatex: Bool = true

    private struct LayoutKey: Equatable {
        var latex: String
        var effectiveFont: MathFont
        var typesettingStyle: TypesettingStyle
        var maxWidth: CGFloat
        var textFallbackFontName: String?
        var userMacros: [String: MathParser.UserMacro]
        var fontProviderID: ObjectIdentifier
    }

    private var lastLayoutKey: LayoutKey?

    #if canImport(UIKit) && !os(watchOS)
    let errorLabel = UILabel()
    var editMenuInteraction: UIEditMenuInteraction?
    #elseif canImport(AppKit)
    let errorLabel = NSTextField(labelWithString: "")
    #endif

    public override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        setupPlatform()
        updateAccessibilityLabel()
    }

    /// Copy the source LaTeX string to the system pasteboard.
    @discardableResult
    public func copyLatexToPasteboard() -> Bool {
        guard allowsCopyingLatex, !latex.isEmpty else { return false }
        #if canImport(UIKit) && !os(watchOS)
        UIPasteboard.general.string = latex
        return true
        #elseif canImport(AppKit)
        let pb = NSPasteboard.general
        pb.clearContents()
        return pb.setString(latex, forType: .string)
        #else
        return false
        #endif
    }

    func updateAccessibilityLabel() {
        let label: String
        if let parseError {
            label = parseError.message.isEmpty
                ? "Math parse error"
                : "Math parse error: \(parseError.message)"
        } else {
            switch accessibilityMode {
            case .custom(let customLabel):
                label = customLabel
            case .plainText:
                let plain = displayList?.accessibilityPlainText ?? ""
                label = plain.isEmpty ? (latex.isEmpty ? "Empty math" : latex) : plain
            case .latexSource:
                label = latex.isEmpty ? "Empty math" : latex
            }
        }
        applyAccessibilityLabelPlatform(label)
    }

    func invalidateMath() {
        lastLayoutKey = nil
        relayout()
        updateAccessibilityLabel()
        invalidateIntrinsicContentSizePlatform()
        setNeedsDisplayPlatform()
    }

    private func effectiveMaxWidth(for size: CGSize) -> CGFloat {
        let hint = preferredMaxLayoutWidth > 0 ? preferredMaxLayoutWidth : size.width
        let insetWidth = contentInsets.leading + contentInsets.trailing
        return max(0, hint - insetWidth)
    }

    private var effectiveMathFont: MathFont {
        #if canImport(UIKit) && !os(watchOS)
        if adjustsFontForContentSizeCategory {
            let scaled = UIFontMetrics.default.scaledValue(for: mathFont.size, compatibleWith: traitCollection)
            return MathFont(name: mathFont.name, size: max(1, scaled))
        }
        #endif
        return mathFont
    }

    private func makeEnvironment(maxWidth: CGFloat, font: MathFont) -> MathEnvironment {
        MathEnvironment(
            font: font,
            style: typesettingStyle.mathStyle,
            maxWidth: maxWidth,
            textFallbackFontName: textFallbackFontName
        )
    }

    private func fontProviderID() -> ObjectIdentifier {
        if type(of: fonts) is AnyObject.Type {
            return ObjectIdentifier(fonts as AnyObject)
        }
        return ObjectIdentifier(type(of: fonts))
    }

    private func relayout(for size: CGSize? = nil) {
        let layoutSize = size ?? bounds.size
        let maxWidth = effectiveMaxWidth(for: layoutSize)
        let resolvedFont = effectiveMathFont
        let key = LayoutKey(
            latex: latex,
            effectiveFont: resolvedFont,
            typesettingStyle: typesettingStyle,
            maxWidth: maxWidth,
            textFallbackFontName: textFallbackFontName,
            userMacros: userMacros,
            fontProviderID: fontProviderID()
        )
        if lastLayoutKey == key, (displayList != nil || parseError != nil) {
            return
        }
        lastLayoutKey = key

        parseError = nil
        displayList = nil
        let env = makeEnvironment(maxWidth: maxWidth, font: resolvedFont)
        do {
            displayList = try MathRenderer(
                environment: env,
                fonts: fonts,
                userMacros: userMacros
            ).layout(latex: latex)
            updateErrorLabelPlatform(nil)
        } catch let error as ParseError {
            parseError = error
            updateErrorLabelPlatform(error.message)
        } catch {
            let wrapped = ParseError(code: .internalError, message: error.localizedDescription)
            parseError = wrapped
            updateErrorLabelPlatform(wrapped.message)
        }
    }

    private func contentSize(for display: DisplayList) -> CGSize {
        CGSize(
            width: display.width + contentInsets.leading + contentInsets.trailing,
            height: display.ascent + display.descent + contentInsets.top + contentInsets.bottom
        )
    }

    public func sizeThatFitsMath(_ size: CGSize) -> CGSize {
        let env = makeEnvironment(maxWidth: effectiveMaxWidth(for: size), font: effectiveMathFont)
        do {
            let display = try MathRenderer(
                environment: env,
                fonts: fonts,
                userMacros: userMacros
            ).layout(latex: latex)
            return contentSize(for: display)
        } catch {
            return CGSize(width: max(120, size.width), height: 24)
        }
    }

    #if canImport(UIKit) && !os(watchOS)
    /// Aligns with surrounding UILabel text when used in baseline-aligned stacks.
    open var firstBaselineOffsetFromTop: CGFloat {
        let ascent = displayList?.ascent ?? max(mathFont.size * 0.8, 12)
        return contentInsets.top + ascent
    }

    open var lastBaselineOffsetFromBottom: CGFloat {
        let descent = displayList?.descent ?? max(mathFont.size * 0.2, 4)
        return contentInsets.bottom + descent
    }

    public override var intrinsicContentSize: CGSize {
        sizeThatFitsMath(
            CGSize(
                width: preferredMaxLayoutWidth > 0 ? preferredMaxLayoutWidth : UIView.noIntrinsicMetric,
                height: UIView.noIntrinsicMetric
            )
        )
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        relayout(for: bounds.size)
        layoutErrorLabelPlatform()
    }

    public override func draw(_ rect: CGRect) {
        super.draw(rect)
        guard let display = displayList, let ctx = UIGraphicsGetCurrentContext() else { return }
        drawMath(display, in: ctx, bounds: bounds)
    }

    public override var canBecomeFirstResponder: Bool { allowsCopyingLatex }

    public override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(copy(_:)) {
            return allowsCopyingLatex && !latex.isEmpty
        }
        return super.canPerformAction(action, withSender: sender)
    }

    public override func copy(_ sender: Any?) {
        _ = copyLatexToPasteboard()
    }

    #elseif canImport(AppKit)
    /// Aligns with surrounding NSTextField / labels in baseline-aligned Auto Layout.
    public override var firstBaselineOffsetFromTop: CGFloat {
        let ascent = displayList?.ascent ?? max(mathFont.size * 0.8, 12)
        return contentInsets.top + ascent
    }

    public override var lastBaselineOffsetFromBottom: CGFloat {
        let descent = displayList?.descent ?? max(mathFont.size * 0.2, 4)
        return contentInsets.bottom + descent
    }

    public override var intrinsicContentSize: NSSize {
        sizeThatFitsMath(
            CGSize(
                width: preferredMaxLayoutWidth > 0 ? preferredMaxLayoutWidth : NSView.noIntrinsicMetric,
                height: NSView.noIntrinsicMetric
            )
        )
    }

    public override var isFlipped: Bool { true }

    public override func layout() {
        super.layout()
        relayout(for: bounds.size)
        layoutErrorLabelPlatform()
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let display = displayList, let ctx = NSGraphicsContext.current?.cgContext else { return }
        drawMath(display, in: ctx, bounds: bounds)
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        guard allowsCopyingLatex, !latex.isEmpty else { return super.menu(for: event) }
        let menu = NSMenu()
        menu.addItem(
            withTitle: "Copy LaTeX",
            action: #selector(copyLatexAction),
            keyEquivalent: ""
        )
        return menu
    }

    public override var acceptsFirstResponder: Bool { true }

    @objc public func copy(_ sender: Any?) {
        _ = copyLatexToPasteboard()
    }
    #endif

    private func drawMath(_ display: DisplayList, in ctx: CGContext, bounds: CGRect) {
        ctx.saveGState()

        let availableWidth = bounds.width - contentInsets.leading - contentInsets.trailing
        let availableHeight = bounds.height - contentInsets.top - contentInsets.bottom
        let textX: CGFloat
        switch textAlignment {
        case .left:
            textX = contentInsets.leading
        case .center:
            textX = contentInsets.leading + max(0, (availableWidth - display.width) / 2)
        case .right:
            textX = bounds.width - contentInsets.trailing - display.width
        }

        let contentHeight = display.ascent + display.descent
        let textYDown = contentInsets.top + max(0, (availableHeight - contentHeight) / 2) + display.ascent

        // Platform contexts are y-down; flip to math y-up around the baseline.
        ctx.translateBy(x: textX, y: textYDown)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(display, at: .zero, foregroundColor: textColor.cgColor, fonts: fonts)
        ctx.restoreGState()
    }
}

#endif
