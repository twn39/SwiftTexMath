import Testing
import CoreGraphics
import Foundation
@testable import SwiftTexMathCore

@Suite("MathRenderer CGContext Tests")
struct MathRendererCGContextTests {
    @Test("MathRenderer render into bitmap CGContext")
    func testRenderIntoBitmapCGContext() throws {
        let width = 200
        let height = 100
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            #expect(Bool(false), "Failed to create CGContext")
            return
        }

        let renderer = MathRenderer()
        let blackColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)

        // Exercise render convenience method
        try renderer.render(#"\int_{0}^{\infty} e^{-x^2} dx"#, in: context, at: CGPoint(x: 10, y: 50), foregroundColor: blackColor)

        // Exercise direct draw method
        let display = try renderer.layout(latex: #"A = \pi r^2"#)
        renderer.draw(display, in: context, at: CGPoint(x: 10, y: 20), foregroundColor: blackColor)

        // Exercise supplementary-plane scalar fallback when glyphIDs is empty
        let font = MathFont(name: .latinModern, size: 20)
        let suppRun = GlyphRun(
            text: "x\u{1D44E}y",
            font: font,
            ascent: 14,
            descent: 4,
            width: 30,
            glyphIDs: []
        )
        let suppDisplay = DisplayList(ascent: 14, descent: 4, width: 30, children: [.glyphs(suppRun)])
        renderer.draw(suppDisplay, in: context, at: CGPoint(x: 10, y: 70), foregroundColor: blackColor)

        #expect(Bool(true))
    }
}
