@preconcurrency import CoreGraphics
@preconcurrency import CoreText
import Foundation

/// Vector SVG export for laid-out math (glyph outlines + stroked rules).
///
/// Coordinates: math is y-up on the baseline; the root group flips to SVG y-down
/// so outlines from Core Text need no extra scale. Glyphs are emitted as `<path>`
/// via `CTFontCreatePathForGlyph` (no font embedding required).
public enum MathSVG {
    public struct Options: Sendable {
        public var padding: CGFloat
        /// CSS / SVG color for strokes and glyph fills (default black).
        public var foregroundCSS: String
        /// Optional background fill (CSS color). `nil` = transparent.
        public var backgroundCSS: String?
        /// Include `<?xml …?>` declaration (useful for standalone `.svg` files).
        public var includeXMLDeclaration: Bool
        /// Decimal places for path / transform numbers.
        public var precision: Int
        /// When true, reuses SVG glyph paths via <defs> symbols for repeating characters.
        public var reuseGlyphPaths: Bool

        public init(
            padding: CGFloat = 4,
            foregroundCSS: String = "#000000",
            backgroundCSS: String? = nil,
            includeXMLDeclaration: Bool = true,
            precision: Int = 3,
            reuseGlyphPaths: Bool = false
        ) {
            self.padding = padding
            self.foregroundCSS = foregroundCSS
            self.backgroundCSS = backgroundCSS
            self.includeXMLDeclaration = includeXMLDeclaration
            self.precision = max(0, min(precision, 8))
            self.reuseGlyphPaths = reuseGlyphPaths
        }

        public static let darkMode = Options(
            padding: 4,
            foregroundCSS: "#FFFFFF",
            backgroundCSS: "#000000",
            includeXMLDeclaration: true,
            precision: 3
        )

        public static let transparent = Options(
            padding: 4,
            foregroundCSS: "#000000",
            backgroundCSS: nil,
            includeXMLDeclaration: true,
            precision: 3
        )
    }

    public struct Result: Sendable {
        public var svg: String
        /// Logical size in points (viewBox / width / height).
        public var size: CGSize
        public var display: DisplayList
        /// Baseline offset in points from the bottom of the SVG viewBox frame.
        public var baselineOffset: CGFloat

        public init(svg: String, size: CGSize, display: DisplayList, baselineOffset: CGFloat = 0) {
            self.svg = svg
            self.size = size
            self.display = display
            self.baselineOffset = baselineOffset
        }

        public var data: Data {
            Data(svg.utf8)
        }
    }

    /// Parse + layout + SVG string.
    public static func render(
        latex: String,
        environment: MathEnvironment = MathEnvironment(),
        fonts: any FontProviding = FontRegistry.shared,
        options: Options = Options()
    ) throws -> Result {
        let renderer = MathRenderer(environment: environment, fonts: fonts)
        let display = try renderer.layout(latex: latex)
        return render(display: display, fonts: fonts, options: options)
    }

    /// SVG for an existing display list.
    public static func render(
        display: DisplayList,
        fonts: any FontProviding = FontRegistry.shared,
        options: Options = Options()
    ) -> Result {
        let pad = max(options.padding, 0)
        let width = max(display.width + 2 * pad, 1)
        let height = max(display.ascent + display.descent + 2 * pad, 1)
        let size = CGSize(width: width, height: height)

        var emitter = Emitter(fonts: fonts, options: options)
        // Place baseline at (pad, pad+ascent) then flip y so math y-up matches SVG.
        emitter.openGroup(
            transform:
                "translate(\(emitter.fmt(pad)), \(emitter.fmt(pad + display.ascent))) scale(1, -1)"
        )
        emitter.emit(display, origin: .zero, color: options.foregroundCSS)
        emitter.closeGroup()

        var body = ""
        if let bg = options.backgroundCSS {
            body +=
                #"<rect width="\#(fmt(width, options))" height="\#(fmt(height, options))" fill="\#(escapeXML(bg))"/>"#
                + "\n"
        }
        let materialized = emitter.materialize(reuseGlyphPaths: options.reuseGlyphPaths)
        if !materialized.defs.isEmpty {
            body = materialized.defs + "\n" + body
        }
        body += materialized.body

        var svg = ""
        if options.includeXMLDeclaration {
            svg += #"<?xml version="1.0" encoding="UTF-8"?>"# + "\n"
        }
        let xlinkNS = materialized.usesXLink ? #" xmlns:xlink="http://www.w3.org/1999/xlink""# : ""
        svg += #"<svg xmlns="http://www.w3.org/2000/svg"\#(xlinkNS) width="\#(fmt(width, options))" height="\#(fmt(height, options))" viewBox="0 0 \#(fmt(width, options)) \#(fmt(height, options))">"# + "\n"
        svg += body + "\n"
        svg += "</svg>"

        return Result(svg: svg, size: size, display: display, baselineOffset: pad + display.descent)
    }

    // MARK: - Emitter

    private struct Emitter {
        enum Fragment {
            case raw(String)
            case path(tx: CGFloat, ty: CGFloat, d: String, color: String)
        }

        let fonts: any FontProviding
        let options: Options
        let maxDepth: Int
        var fragments: [Fragment] = []
        var pathCounts: [String: Int] = [:]
        var depth: Int = 0

        init(
            fonts: any FontProviding,
            options: Options,
            maxDepth: Int = DisplayTraversal.defaultMaxDepth
        ) {
            self.fonts = fonts
            self.options = options
            self.maxDepth = maxDepth
        }

        mutating func openGroup(transform: String) {
            fragments.append(.raw(#"<g transform="\#(transform)">"#))
        }

        mutating func closeGroup() {
            fragments.append(.raw("</g>"))
        }

        mutating func appendPath(tx: CGFloat, ty: CGFloat, d: String, color: String) {
            pathCounts[d, default: 0] += 1
            fragments.append(.path(tx: tx, ty: ty, d: d, color: color))
        }

        func materialize(reuseGlyphPaths: Bool) -> (defs: String, body: String, usesXLink: Bool) {
            var idByPath: [String: String] = [:]
            var defLines: [String] = []

            if reuseGlyphPaths {
                let repeated = pathCounts.filter { $0.value >= 2 }.keys
                if !repeated.isEmpty {
                    let prefix = "stm-\(fnv1aHex(fragments))-"
                    var nextID = 0
                    for fragment in fragments {
                        guard case .path(_, _, let d, _) = fragment else { continue }
                        guard (pathCounts[d] ?? 0) >= 2, idByPath[d] == nil else { continue }
                        let id = "\(prefix)\(nextID)"
                        nextID += 1
                        idByPath[d] = id
                        defLines.append(#"  <path id="\#(id)" d="\#(d)"/>"#)
                    }
                }
            }

            var lines: [String] = []
            lines.reserveCapacity(fragments.count)
            for fragment in fragments {
                switch fragment {
                case .raw(let s):
                    lines.append(s)
                case .path(let tx, let ty, let d, let color):
                    if let id = idByPath[d] {
                        let ref = "#\(id)"
                        lines.append(
                            #"<g transform="translate(\#(fmt(tx)) \#(fmt(ty)))"><use href="\#(ref)" xlink:href="\#(ref)" fill="\#(escapeXML(color))"/></g>"#
                        )
                    } else {
                        lines.append(
                            #"<path transform="translate(\#(fmt(tx)) \#(fmt(ty)))" d="\#(d)" fill="\#(escapeXML(color))"/>"#
                        )
                    }
                }
            }

            let defs = defLines.isEmpty ? "" : "<defs>\n" + defLines.joined(separator: "\n") + "\n</defs>"
            return (defs, lines.joined(separator: "\n"), !defLines.isEmpty)
        }

        private func fnv1aHex(_ fragments: [Fragment]) -> String {
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            for fragment in fragments {
                guard case .path(_, _, let d, _) = fragment else { continue }
                for byte in d.utf8 {
                    hash ^= UInt64(byte)
                    hash &*= 0x100_0000_01b3
                }
            }
            return String(format: "%08x", UInt32(truncatingIfNeeded: hash ^ (hash >> 32)))
        }

        mutating func emit(_ display: DisplayList, origin: CGPoint, color: String) {
            guard depth <= maxDepth else { return }
            let ox = origin.x + display.position.x
            let oy = origin.y + display.position.y
            depth += 1
            defer { depth -= 1 }
            for child in display.children {
                emit(child, origin: CGPoint(x: ox, y: oy), color: color)
            }
        }

        mutating func emit(_ node: DisplayNode, origin: CGPoint, color: String) {
            guard depth <= maxDepth else { return }
            switch node {
            case .list(let list):
                emit(list, origin: origin, color: color)
            case .glyphs(let run):
                emitGlyphs(run, origin: origin, color: color)
            case .fraction(let fraction):
                emitFraction(fraction, origin: origin, color: color)
            case .radical(let radical):
                emitRadical(radical, origin: origin, color: color)
            case .line(let line):
                emitLine(line, origin: origin, color: color)
            case .largeOperator(let op):
                emitLargeOperator(op, origin: origin, color: color)
            case .colored(let colored):
                emitColored(colored, origin: origin, color: color)
            case .rule(let rule):
                emitRule(rule, origin: origin, color: color)
            case .box(let box):
                emitBox(box, origin: origin, color: color)
            case .stack(let stack):
                emitStack(stack, origin: origin, color: color)
            }
        }

        mutating func emitGlyphs(_ run: GlyphRun, origin: CGPoint, color: String) {
            let base = CGPoint(
                x: origin.x + run.position.x,
                y: origin.y + run.position.y - run.shiftDown
            )
            let ctFont = resolveCTFont(for: run)

            // Fallback runs (CJK, emoji, custom text fallback) use CTLine so font cascade,
            // shaping, and advances match Typesetter / CGContext exactly.
            if run.usesSystemFallback || run.fallbackFontName != nil {
                emitCTLineGlyphs(text: run.text, base: base, ctFont: ctFont, color: color)
                return
            }

            let glyphs = resolveGlyphs(run: run, ctFont: ctFont)
            let positions = glyphPositions(run: run, glyphs: glyphs, ctFont: ctFont)
            let scalars = Array(run.text.unicodeScalars)

            for i in glyphs.indices {
                let g = glyphs[i]
                let p = positions[i]
                let tx = base.x + p.x
                let ty = base.y + p.y
                if g != 0, let path = CTFontCreatePathForGlyph(ctFont, g, nil) {
                    let d = cgPathToSVG(path)
                    if !d.isEmpty {
                        appendPath(tx: tx, ty: ty, d: d, color: color)
                        continue
                    }
                }

                // Missing glyph outline in math font: resolve single scalar via CTLine cascade.
                let scalar: UnicodeScalar? = scalars.count == 1 ? scalars[0] : (i < scalars.count ? scalars[i] : nil)
                if let scalar {
                    let fallbackBaseFont = CTFontCreateUIFontForLanguage(.system, run.font.size, nil)
                        ?? CTFontCreateWithName("Helvetica" as CFString, run.font.size, nil)
                    emitCTLineGlyphs(
                        text: String(scalar),
                        base: CGPoint(x: tx, y: ty),
                        ctFont: fallbackBaseFont,
                        color: color
                    )
                }
            }
        }

        private mutating func emitCTLineGlyphs(
            text: String,
            base: CGPoint,
            ctFont: CTFont,
            color: String
        ) {
            guard !text.isEmpty else { return }
            let attributed = NSAttributedString(
                string: text,
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): ctFont]
            )
            let line = CTLineCreateWithAttributedString(attributed)
            guard let ctRuns = CTLineGetGlyphRuns(line) as? [CTRun] else { return }
            let utf16Units = Array(text.utf16)

            for ctRun in ctRuns {
                let count = CTRunGetGlyphCount(ctRun)
                guard count > 0 else { continue }
                let attrs = CTRunGetAttributes(ctRun) as NSDictionary
                let rawFont = attrs[kCTFontAttributeName as String] as CFTypeRef?
                let runFont: CTFont = if let rawFont, CFGetTypeID(rawFont) == CTFontGetTypeID() {
                    // Safe after CFGetTypeID check against CTFontGetTypeID().
                    unsafeDowncast(rawFont, to: CTFont.self)
                } else {
                    ctFont
                }

                var glyphs = [CGGlyph](repeating: 0, count: count)
                var positions = [CGPoint](repeating: .zero, count: count)
                var indices = [CFIndex](repeating: 0, count: count)
                CTRunGetGlyphs(ctRun, CFRangeMake(0, 0), &glyphs)
                CTRunGetPositions(ctRun, CFRangeMake(0, 0), &positions)
                CTRunGetStringIndices(ctRun, CFRangeMake(0, 0), &indices)

                for i in 0..<count {
                    let tx = base.x + positions[i].x
                    let ty = base.y + positions[i].y
                    let g = glyphs[i]
                    if g != 0, let path = CTFontCreatePathForGlyph(runFont, g, nil) {
                        let d = cgPathToSVG(path)
                        if !d.isEmpty {
                            appendPath(tx: tx, ty: ty, d: d, color: color)
                            continue
                        }
                    }

                    // Bitmap/non-outline glyph fallback (e.g. color emoji): emit portable <text>.
                    let start = indices[i]
                    let end = (i + 1 < count) ? indices[i + 1] : utf16Units.count
                    if start >= 0, end > start, end <= utf16Units.count {
                        let slice = String(decoding: utf16Units[start..<end], as: UTF16.self)
                        if slice.unicodeScalars.contains(where: { !CharacterSet.controlCharacters.contains($0) }) {
                            let escaped = escapeXML(slice)
                            let size = fmt(CTFontGetSize(runFont))
                            fragments.append(
                                .raw(#"<text transform="translate(\#(fmt(tx)) \#(fmt(ty))) scale(1, -1)" font-size="\#(size)" fill="\#(escapeXML(color))" font-family="sans-serif">\#(escaped)</text>"#)
                            )
                        }
                    }
                }
            }
        }

        mutating func emitFraction(_ fraction: FractionDisplay, origin: CGPoint, color: String) {
            guard depth <= maxDepth else { return }
            let ox = origin.x + fraction.position.x
            let oy = origin.y + fraction.position.y
            depth += 1
            defer { depth -= 1 }
            var num = fraction.numerator
            num.position = CGPoint(x: num.position.x, y: fraction.numeratorOffset)
            emit(num, origin: CGPoint(x: ox, y: oy), color: color)
            var den = fraction.denominator
            den.position = CGPoint(x: den.position.x, y: -fraction.denominatorOffset)
            emit(den, origin: CGPoint(x: ox, y: oy), color: color)
            if fraction.ruleThickness > 0 {
                strokeLine(
                    x1: ox,
                    y1: oy + fraction.ruleOffset,
                    x2: ox + fraction.width,
                    y2: oy + fraction.ruleOffset,
                    thickness: fraction.ruleThickness,
                    color: color
                )
            }
            if let slash = fraction.slash {
                emitGlyphs(slash, origin: CGPoint(x: ox, y: oy), color: color)
            }
        }

        mutating func emitRadical(_ radical: RadicalDisplay, origin: CGPoint, color: String) {
            guard depth <= maxDepth else { return }
            let ox = origin.x + radical.position.x
            let oy = origin.y + radical.position.y
            depth += 1
            defer { depth -= 1 }
            if let degree = radical.degree {
                emit(degree, origin: CGPoint(x: ox, y: oy), color: color)
            }
            emitGlyphs(radical.radicalGlyph, origin: CGPoint(x: ox, y: oy), color: color)
            emit(radical.radicand, origin: CGPoint(x: ox, y: oy), color: color)
            let startX = ox + radical.radicand.position.x
            let barY = oy + radical.ruleOffset
            strokeLine(
                x1: startX,
                y1: barY,
                x2: startX + radical.radicand.width,
                y2: barY,
                thickness: radical.ruleThickness,
                color: color
            )
        }

        mutating func emitLine(_ line: LineDisplay, origin: CGPoint, color: String) {
            guard depth <= maxDepth else { return }
            let ox = origin.x + line.position.x
            let oy = origin.y + line.position.y
            depth += 1
            defer { depth -= 1 }
            emit(line.inner, origin: CGPoint(x: ox, y: oy), color: color)
            strokeLine(
                x1: ox,
                y1: oy + line.ruleOffset,
                x2: ox + line.width,
                y2: oy + line.ruleOffset,
                thickness: line.ruleThickness,
                color: color
            )
        }

        mutating func emitLargeOperator(
            _ op: LargeOperatorDisplay,
            origin: CGPoint,
            color: String
        ) {
            guard depth <= maxDepth else { return }
            let ox = origin.x + op.position.x
            let oy = origin.y + op.position.y
            depth += 1
            defer { depth -= 1 }
            emitGlyphs(op.nucleus, origin: CGPoint(x: ox, y: oy), color: color)
            if let upper = op.upperLimit {
                emit(upper, origin: CGPoint(x: ox, y: oy), color: color)
            }
            if let lower = op.lowerLimit {
                emit(lower, origin: CGPoint(x: ox, y: oy), color: color)
            }
        }

        mutating func emitColored(_ colored: ColoredDisplay, origin: CGPoint, color: String) {
            guard depth <= maxDepth else { return }
            let ox = origin.x + colored.position.x
            let oy = origin.y + colored.position.y
            depth += 1
            defer { depth -= 1 }
            let css = rgbaCSS(
                red: colored.red,
                green: colored.green,
                blue: colored.blue,
                alpha: colored.alpha
            )
            if colored.fillsBackground {
                let x = ox
                let y = oy - colored.descent
                let w = colored.width
                let h = colored.ascent + colored.descent
                fragments.append(.raw(
                    #"<rect x="\#(fmt(x))" y="\#(fmt(y))" width="\#(fmt(w))" height="\#(fmt(h))" fill="\#(escapeXML(css))"/>"#
                ))
                emit(colored.inner, origin: CGPoint(x: ox, y: oy), color: color)
            } else {
                emit(colored.inner, origin: CGPoint(x: ox, y: oy), color: css)
            }
        }

        mutating func emitRule(_ rule: RuleDisplay, origin: CGPoint, color: String) {
            let ox = origin.x + rule.position.x
            let oy = origin.y + rule.position.y
            if rule.isVertical {
                strokeLine(
                    x1: ox + rule.width / 2,
                    y1: oy + rule.ascent,
                    x2: ox + rule.width / 2,
                    y2: oy - rule.descent,
                    thickness: rule.thickness,
                    color: color
                )
            } else {
                strokeLine(
                    x1: ox,
                    y1: oy,
                    x2: ox + rule.width,
                    y2: oy,
                    thickness: rule.thickness,
                    color: color
                )
            }
        }

        mutating func emitBox(_ box: BoxDisplay, origin: CGPoint, color: String) {
            guard depth <= maxDepth else { return }
            let ox = origin.x + box.position.x
            let oy = origin.y + box.position.y
            depth += 1
            defer { depth -= 1 }
            if box.drawChild {
                var child = box.child
                child.position = CGPoint(x: box.childOffsetX, y: 0)
                emit(child, origin: CGPoint(x: ox, y: oy), color: color)
            }
            emitStrike(box: box, origin: CGPoint(x: ox, y: oy), color: color)
        }

        mutating func emitStrike(box: BoxDisplay, origin: CGPoint, color: String) {
            let w = box.width
            let top = box.ascent
            let bot = -box.descent
            let t = box.strikeThickness
            switch box.strike {
            case .none:
                return
            case .forward:
                strokeLine(x1: origin.x, y1: origin.y + bot, x2: origin.x + w, y2: origin.y + top, thickness: t, color: color)
            case .backward:
                strokeLine(x1: origin.x, y1: origin.y + top, x2: origin.x + w, y2: origin.y + bot, thickness: t, color: color)
            case .cross:
                strokeLine(x1: origin.x, y1: origin.y + bot, x2: origin.x + w, y2: origin.y + top, thickness: t, color: color)
                strokeLine(x1: origin.x, y1: origin.y + top, x2: origin.x + w, y2: origin.y + bot, thickness: t, color: color)
            case .horizontal:
                let y = origin.y + box.strikeVerticalOffset
                strokeLine(x1: origin.x, y1: y, x2: origin.x + w, y2: y, thickness: t, color: color)
            case .frame:
                let pad = t * 2
                let x = origin.x - pad
                let y = origin.y + bot - pad
                let rw = w + 2 * pad
                let rh = top - bot + 2 * pad
                fragments.append(.raw(
                    #"<rect x="\#(fmt(x))" y="\#(fmt(y))" width="\#(fmt(rw))" height="\#(fmt(rh))" fill="none" stroke="\#(escapeXML(color))" stroke-width="\#(fmt(t))"/>"#
                ))
            }
        }

        mutating func emitStack(_ stack: StackDisplay, origin: CGPoint, color: String) {
            guard depth <= maxDepth else { return }
            let ox = origin.x + stack.position.x
            let oy = origin.y + stack.position.y
            depth += 1
            defer { depth -= 1 }
            emit(stack.base, origin: CGPoint(x: ox, y: oy), color: color)
            if let over = stack.over {
                emit(over, origin: CGPoint(x: ox, y: oy), color: color)
            }
            if let under = stack.under {
                emit(under, origin: CGPoint(x: ox, y: oy), color: color)
            }
        }

        mutating func strokeLine(
            x1: CGFloat,
            y1: CGFloat,
            x2: CGFloat,
            y2: CGFloat,
            thickness: CGFloat,
            color: String
        ) {
            fragments.append(.raw(
                #"<line x1="\#(fmt(x1))" y1="\#(fmt(y1))" x2="\#(fmt(x2))" y2="\#(fmt(y2))" stroke="\#(escapeXML(color))" stroke-width="\#(fmt(thickness))" stroke-linecap="butt"/>"#
            ))
        }

        func resolveCTFont(for run: GlyphRun) -> CTFont {
            if let name = run.fallbackFontName {
                return CTFontCreateWithName(name as CFString, run.font.size, nil)
            }
            if run.usesSystemFallback {
                return CTFontCreateUIFontForLanguage(.system, run.font.size, nil)
                    ?? CTFontCreateWithName("Helvetica" as CFString, run.font.size, nil)
            }
            if let metrics = fonts.metrics(for: run.font) {
                return metrics.ctFont
            }
            return CTFontCreateWithName("Helvetica" as CFString, run.font.size, nil)
        }

        func resolveGlyphs(run: GlyphRun, ctFont: CTFont) -> [CGGlyph] {
            if !run.glyphIDs.isEmpty, !run.usesSystemFallback, run.fallbackFontName == nil {
                return run.glyphIDs.map { CGGlyph($0) }
            }
            return ctFont.resolveGlyphs(for: run.text)
        }

        func glyphPositions(run: GlyphRun, glyphs: [CGGlyph], ctFont: CTFont) -> [CGPoint] {
            var positions = [CGPoint](repeating: .zero, count: glyphs.count)
            if !run.glyphOffsetsY.isEmpty, run.glyphOffsetsY.count == glyphs.count {
                for i in glyphs.indices {
                    positions[i] = CGPoint(x: 0, y: run.glyphOffsetsY[i])
                }
            } else if !run.glyphOffsetsX.isEmpty, run.glyphOffsetsX.count == glyphs.count {
                for i in glyphs.indices {
                    positions[i] = CGPoint(x: run.glyphOffsetsX[i], y: 0)
                }
            } else {
                var advances = [CGSize](repeating: .zero, count: glyphs.count)
                CTFontGetAdvancesForGlyphs(ctFont, .horizontal, glyphs, &advances, glyphs.count)
                var x: CGFloat = 0
                for i in glyphs.indices {
                    positions[i] = CGPoint(x: x, y: 0)
                    x += advances[i].width
                }
            }
            return positions
        }

        func fmt(_ value: CGFloat) -> String {
            MathSVG.fmt(value, options)
        }

        func cgPathToSVG(_ path: CGPath) -> String {
            MathSVG.cgPathToSVG(path, precision: options.precision)
        }
    }

    // MARK: - Formatting helpers

    private static func fmt(_ value: CGFloat, _ options: Options) -> String {
        fmt(value, precision: options.precision)
    }

    private static func fmt(_ value: CGFloat, precision: Int) -> String {
        if value == 0 { return "0" }
        let absVal = abs(value)
        if absVal >= 1000 || (absVal < 0.001 && absVal > 0) {
            return String(format: "%.\(precision)g", Double(value))
        }
        var s = String(format: "%.\(precision)f", Double(value))
        // Trim trailing zeros
        while s.contains("."), s.hasSuffix("0") {
            s.removeLast()
        }
        if s.hasSuffix(".") { s.removeLast() }
        if s == "-0" { return "0" }
        return s
    }

    private static func escapeXML(_ string: String) -> String {
        string
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func rgbaCSS(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) -> String {
        let r = Int((red * 255).rounded().clamped(to: 0...255))
        let g = Int((green * 255).rounded().clamped(to: 0...255))
        let b = Int((blue * 255).rounded().clamped(to: 0...255))
        if alpha >= 0.999 {
            return String(format: "#%02x%02x%02x", r, g, b)
        }
        return String(format: "rgba(%d,%d,%d,%.3f)", r, g, b, Double(alpha))
    }

    private static func cgPathToSVG(_ path: CGPath, precision: Int) -> String {
        var d = ""
        path.applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint:
                let p = points[0]
                d += "M\(fmt(p.x, precision: precision)) \(fmt(p.y, precision: precision))"
            case .addLineToPoint:
                let p = points[0]
                d += "L\(fmt(p.x, precision: precision)) \(fmt(p.y, precision: precision))"
            case .addQuadCurveToPoint:
                let c = points[0]
                let p = points[1]
                d +=
                    "Q\(fmt(c.x, precision: precision)) \(fmt(c.y, precision: precision)) \(fmt(p.x, precision: precision)) \(fmt(p.y, precision: precision))"
            case .addCurveToPoint:
                let c1 = points[0]
                let c2 = points[1]
                let p = points[2]
                let c1Str = "\(fmt(c1.x, precision: precision)) \(fmt(c1.y, precision: precision))"
                let c2Str = "\(fmt(c2.x, precision: precision)) \(fmt(c2.y, precision: precision))"
                let pStr = "\(fmt(p.x, precision: precision)) \(fmt(p.y, precision: precision))"
                d += "C\(c1Str) \(c2Str) \(pStr)"
            case .closeSubpath:
                d += "Z"
            @unknown default:
                break
            }
        }
        return d
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
