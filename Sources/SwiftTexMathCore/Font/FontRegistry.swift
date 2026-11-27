@preconcurrency import CoreGraphics
@preconcurrency import CoreText
import Foundation
import os

/// Resolves `FontMetrics` for a math font (injectable for tests / alternate fonts).
///
/// The default implementation is ``FontRegistry/shared``. SwiftUI’s `DisplayProvider`
/// caches layout for both default and custom providers keyed by provider identity.
public protocol FontProviding: Sendable {
    func metrics(for font: MathFont) -> FontMetrics?
}

/// Thread-safe loader for bundled math fonts + MATH plists.
public final class FontRegistry: Sendable, FontProviding {
    public static let shared = FontRegistry()

    private struct CacheState: Sendable {
        var graphicsFonts: [MathFont.Name: CGFont] = [:]
        var tables: [MathFont.Name: FontTable] = [:]
        var ctFonts: [MathFont: CTFont] = [:]
        var metricsCache: [MathFont: FontMetrics] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: CacheState())

    private init() {}

    public func metrics(for font: MathFont) -> FontMetrics? {
        enum LookupResult {
            case hit(FontMetrics)
            case needsFontLoad
            case ready(CGFont, FontTable, CTFont?)
        }

        let initial: LookupResult = state.withLock { s in
            if let cached = s.metricsCache[font] {
                return .hit(cached)
            }
            if let cgFont = s.graphicsFonts[font.name], let table = s.tables[font.name] {
                return .ready(cgFont, table, s.ctFonts[font])
            }
            return .needsFontLoad
        }

        switch initial {
        case .hit(let cached):
            return cached
        case .ready(let cgFont, let table, let existingCTFont):
            let ctFont = existingCTFont ?? CTFontCreateWithGraphicsFont(cgFont, font.size, nil, nil)
            let metrics = FontMetrics(
                font: font,
                unitsPerEm: UInt(cgFont.unitsPerEm),
                table: table,
                ctFont: ctFont,
                cgFont: cgFont
            )
            return state.withLock { s in
                if let cached = s.metricsCache[font] {
                    return cached
                }
                if s.ctFonts[font] == nil {
                    s.ctFonts[font] = ctFont
                }
                s.metricsCache[font] = metrics
                return metrics
            }
        case .needsFontLoad:
            // Perform disk I/O, plist decoding, and font registration outside the lock.
            guard let loaded = loadFontResource(name: font.name) else {
                return nil
            }
            return state.withLock { s in
                if let cached = s.metricsCache[font] {
                    return cached
                }
                let cgFont: CGFont
                let table: FontTable
                if let existingFont = s.graphicsFonts[font.name], let existingTable = s.tables[font.name] {
                    cgFont = existingFont
                    table = existingTable
                } else {
                    CTFontManagerRegisterGraphicsFont(loaded.0, nil)
                    s.graphicsFonts[font.name] = loaded.0
                    s.tables[font.name] = loaded.1
                    cgFont = loaded.0
                    table = loaded.1
                }
                let ctFont = s.ctFonts[font] ?? {
                    let created = CTFontCreateWithGraphicsFont(cgFont, font.size, nil, nil)
                    s.ctFonts[font] = created
                    return created
                }()
                let metrics = FontMetrics(
                    font: font,
                    unitsPerEm: UInt(cgFont.unitsPerEm),
                    table: table,
                    ctFont: ctFont,
                    cgFont: cgFont
                )
                s.metricsCache[font] = metrics
                return metrics
            }
        }
    }

    private func loadFontResource(name: MathFont.Name) -> (CGFont, FontTable)? {
        guard
            let bundleURL = Bundle.module.url(forResource: "mathFonts", withExtension: "bundle"),
            let resourceBundle = Bundle(url: bundleURL),
            let otfURL = resourceBundle.url(forResource: name.rawValue, withExtension: "otf"),
            let plistURL = resourceBundle.url(forResource: name.rawValue, withExtension: "plist"),
            let data = try? Data(contentsOf: otfURL),
            let provider = CGDataProvider(data: data as CFData),
            let cgFont = CGFont(provider),
            let plistData = try? Data(contentsOf: plistURL),
            let table = try? PropertyListDecoder().decode(FontTable.self, from: plistData)
        else {
            return nil
        }
        return (cgFont, table)
    }
}
