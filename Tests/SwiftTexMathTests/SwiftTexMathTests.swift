import Testing
@testable import SwiftTexMath
import SwiftTexMathCore

@Test @MainActor
func mathViewConstructible() {
    let view = Math(#"a^2 + b^2 = c^2"#)
        .mathFont(MathFont(name: .latinModern, size: 22))
        .mathTypesettingStyle(.display)
        .mathRenderingMode(.monochrome)
        .mathFonts(FontRegistry.shared)
    _ = view
}

@Test func rendererThroughUIModule() throws {
    let display = try MathRenderer().layout(latex: #"a^2 + b^2 = c^2"#)
    #expect(display.width > 0)
}

@Test func uiModuleWidthConstrainedLayout() throws {
    let font = MathFont(name: .latinModern, size: 18)
    let latex = #"a = b = c = d = e = f"#
    let wide = try MathRenderer(
        environment: MathEnvironment(font: font, maxWidth: 0)
    ).layout(latex: latex)
    let narrow = try MathRenderer(
        environment: MathEnvironment(font: font, maxWidth: 60)
    ).layout(latex: latex)
    #expect(narrow.width <= 61)
    #expect(narrow.ascent + narrow.descent >= wide.ascent + wide.descent)
}

@Test func uiModuleSurfacesParseErrors() {
    #expect(throws: ParseError.self) {
        _ = try MathRenderer().layout(latex: #"\notacommand"#)
    }
}

/// Custom `FontProviding` must not write into `DisplayProvider`'s shared cache.
@Test func displayProviderBypassesCacheForCustomFonts() throws {
    let latex = #"x+y"#
    let font = MathFont(name: .latinModern, size: 20)

    struct EmptyFonts: FontProviding {
        func metrics(for font: MathFont) -> FontMetrics? { nil }
    }

    let shared = DisplayProvider.display(
        for: latex,
        font: font,
        style: .display,
        proposedWidth: 0,
        fonts: FontRegistry.shared
    )
    guard case .success(let cached) = shared else {
        Issue.record("Expected success with shared registry")
        return
    }
    #expect(cached.width > 0)

    let custom = DisplayProvider.display(
        for: latex,
        font: font,
        style: .display,
        proposedWidth: 0,
        fonts: EmptyFonts()
    )
    guard case .success(let empty) = custom else {
        Issue.record("Expected empty success with EmptyFonts")
        return
    }
    #expect(empty.width == 0 || empty.children.isEmpty)

    let again = DisplayProvider.display(
        for: latex,
        font: font,
        style: .display,
        proposedWidth: 0,
        fonts: FontRegistry.shared
    )
    guard case .success(let stillCached) = again else {
        Issue.record("Shared cache should remain valid after custom provider call")
        return
    }
    #expect(stillCached.width == cached.width)
}

@Test func displayProviderPurgeCaches() {
    let font = MathFont(name: .latinModern, size: 20)
    let res1 = DisplayProvider.display(for: "a+b", font: font, style: .display, proposedWidth: 0)
    #expect(res1.isSuccess)
    DisplayProvider.purgeCaches()
    let res2 = DisplayProvider.display(for: "a+b", font: font, style: .display, proposedWidth: 0)
    #expect(res2.isSuccess)
}

@Test func displayProviderWrapsDisplayStyleOnly() throws {
    let font = MathFont(name: .latinModern, size: 18)
    let latex = #"a = b = c = d = e = f"#
    let natural = try DisplayProvider.display(for: latex, font: font, style: .display, proposedWidth: 0).get()
    let wrapped = try DisplayProvider.display(for: latex, font: font, style: .display, proposedWidth: 60).get()
    let inlineText = try DisplayProvider.display(for: latex, font: font, style: .text, proposedWidth: 60).get()

    #expect(wrapped.width <= 61)
    #expect(wrapped.ascent + wrapped.descent > natural.ascent + natural.descent)
    #expect(inlineText.width > 61)
}

@Test func displayProviderExpandsUserMacrosInCache() throws {
    let font = MathFont(name: .latinModern, size: 20)
    let macros = ["RR": MathParser.UserMacro(parameterCount: 0, replacement: #"\mathbb{R}"#)]

    let withoutMacro = DisplayProvider.display(
        for: #"\RR"#,
        font: font,
        style: .display,
        proposedWidth: 0
    )
    #expect(!withoutMacro.isSuccess)

    let withMacro = try DisplayProvider.display(
        for: #"\RR"#,
        font: font,
        style: .display,
        proposedWidth: 0,
        userMacros: macros
    ).get()
    #expect(withMacro.width > 0)
}

@Test @MainActor
func mathViewModifiersAndPrelaidOutInit() throws {
    let context = EquationContext(startNumber: 4)
    let env = MathEnvironment(equationContext: context)
    let result = try MathRenderer(environment: env).layoutDetailed(
        latex: #"\begin{equation} x^2 + y^2 = z^2 \end{equation}"#
    )
    let prelaidOutView = Math(display: result.display, accessibilityLabel: "Pythagoras")
        .mathDynamicType(true)
        .mathAccessibilityMode(.plainText)

    let macroView = Math(#"\RR"#)
        .mathUserMacros(["RR": .init(parameterCount: 0, replacement: #"\mathbb{R}"#)])
        .mathAccessibilityMode(.plainText)
        .mathDynamicType()

    _ = (prelaidOutView, macroView)
}

extension Result {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}

