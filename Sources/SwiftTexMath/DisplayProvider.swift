import os
import SwiftUI
import SwiftTexMathCore

/// Caches parse + layout results for SwiftUI layout/draw passes.
///
/// Automatically caches results across layout passes for default and custom ``FontProviding``
/// implementations to avoid redundant layout calculations.
enum DisplayProvider {
    struct Key: Hashable, Sendable {
        var latex: String
        var font: MathFont
        var style: TypesettingStyle
        var proposedWidth: CGFloat
        var fontProviderID: ObjectIdentifier
        var textFallbackFontName: String?
        var userMacros: [String: MathParser.UserMacro] = [:]
    }

    struct ASTKey: Hashable, Sendable {
        var latex: String
        var userMacros: [String: MathParser.UserMacro]
    }

    private final class LRUCache<Key: Hashable & Sendable, Value: Sendable>: Sendable {
        private struct Entry: Sendable {
            var value: Value
            var prev: Key?
            var next: Key?
        }

        private struct State: Sendable {
            var storage: [Key: Entry] = [:]
            var head: Key?
            var tail: Key?
        }

        private let state = OSAllocatedUnfairLock(initialState: State())
        let capacity: Int

        init(capacity: Int = 256) {
            self.capacity = capacity
        }

        func get(_ key: Key) -> Value? {
            state.withLock { s in
                guard let entry = s.storage[key] else { return nil }
                Self.moveToHead(key, in: &s)
                return entry.value
            }
        }

        func set(_ key: Key, _ value: Value) {
            state.withLock { s in
                if var existing = s.storage[key] {
                    existing.value = value
                    s.storage[key] = existing
                    Self.moveToHead(key, in: &s)
                    return
                }
                s.storage[key] = Entry(value: value, prev: nil, next: nil)
                Self.insertAtHead(key, in: &s)
                if s.storage.count > capacity, let oldest = s.tail {
                    Self.remove(oldest, in: &s)
                    s.storage.removeValue(forKey: oldest)
                }
            }
        }

        func removeAll() {
            state.withLock { s in
                s.storage.removeAll()
                s.head = nil
                s.tail = nil
            }
        }

        private static func moveToHead(_ key: Key, in s: inout State) {
            guard s.head != key else { return }
            remove(key, in: &s)
            insertAtHead(key, in: &s)
        }

        private static func insertAtHead(_ key: Key, in s: inout State) {
            guard var entry = s.storage[key] else { return }
            entry.prev = nil
            entry.next = s.head
            s.storage[key] = entry
            if let oldHead = s.head, var headEntry = s.storage[oldHead] {
                headEntry.prev = key
                s.storage[oldHead] = headEntry
            }
            s.head = key
            if s.tail == nil {
                s.tail = key
            }
        }

        private static func remove(_ key: Key, in s: inout State) {
            guard var entry = s.storage[key] else { return }
            if let prevKey = entry.prev, var prevEntry = s.storage[prevKey] {
                prevEntry.next = entry.next
                s.storage[prevKey] = prevEntry
            } else {
                s.head = entry.next
            }
            if let nextKey = entry.next, var nextEntry = s.storage[nextKey] {
                nextEntry.prev = entry.prev
                s.storage[nextKey] = nextEntry
            } else {
                s.tail = entry.prev
            }
            entry.prev = nil
            entry.next = nil
            s.storage[key] = entry
        }
    }

    private static let displayCache = LRUCache<Key, Result<DisplayList, ParseError>>(capacity: 256)
    private static let astCache = LRUCache<ASTKey, Result<MathList, ParseError>>(capacity: 256)

    #if canImport(Darwin)
    private static let memoryPressureSource: (any DispatchSourceMemoryPressure)? = {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler {
            purgeCaches()
        }
        source.resume()
        return source
    }()
    #endif

    /// Purge all cached ASTs and typeset DisplayLists (e.g. on memory pressure).
    public static func purgeCaches() {
        displayCache.removeAll()
        astCache.removeAll()
    }

    private static func fontProviderIdentifier(_ fonts: any FontProviding) -> ObjectIdentifier {
        if type(of: fonts) is AnyObject.Type {
            return ObjectIdentifier(fonts as AnyObject)
        }
        return ObjectIdentifier(type(of: fonts))
    }

    static func display(
        for latex: String,
        font: MathFont,
        style: TypesettingStyle,
        proposedWidth: CGFloat,
        fonts: any FontProviding = FontRegistry.shared,
        textFallbackFontName: String? = nil,
        userMacros: [String: MathParser.UserMacro] = [:]
    ) -> Result<DisplayList, ParseError> {
        #if canImport(Darwin)
        _ = memoryPressureSource
        #endif
        let providerID = fontProviderIdentifier(fonts)
        // Inline math (.text) stays single-line; display math honors finite proposed width for wrapping.
        let effectiveMaxWidth: CGFloat = (style == .display && proposedWidth.isFinite && proposedWidth > 0)
            ? proposedWidth.rounded()
            : 0
        let key = Key(
            latex: latex,
            font: font,
            style: style,
            proposedWidth: effectiveMaxWidth,
            fontProviderID: providerID,
            textFallbackFontName: textFallbackFontName,
            userMacros: userMacros
        )
        if let cached = displayCache.get(key) {
            return cached
        }

        let astKey = ASTKey(latex: latex, userMacros: userMacros)
        let parsed: Result<MathList, ParseError>
        if let cachedAST = astCache.get(astKey) {
            parsed = cachedAST
        } else {
            do {
                let list = try MathParser.parse(latex, userMacros: userMacros)
                parsed = .success(list)
            } catch let error as ParseError {
                parsed = .failure(error)
            } catch {
                parsed = .failure(ParseError(code: .internalError, message: error.localizedDescription))
            }
            astCache.set(astKey, parsed)
        }

        let result: Result<DisplayList, ParseError>
        switch parsed {
        case .success(let list):
            let env = MathEnvironment(
                font: font,
                style: style.mathStyle,
                maxWidth: effectiveMaxWidth,
                textFallbackFontName: textFallbackFontName
            )
            result = .success(Typesetter.createDisplay(for: list, environment: env, fonts: fonts))
        case .failure(let error):
            result = .failure(error)
        }

        displayCache.set(key, result)
        return result
    }
}
