import Foundation

/// A fetched page kept for repeat visits, and the moment it stops being served.
public struct CachedPage: Equatable, Sendable {
    public var markup: String
    /// Served while `now <= expires`, as NomadNet does (stale once `time.time() > expires`).
    public var expires: Date

    public init(markup: String, expires: Date) {
        self.markup = markup
        self.expires = expires
    }
}

public enum PageCache {
    /// NomadNet's `Browser.DEFAULT_CACHE_TIME`: what a page without a cache header gets.
    public static let defaultLifetime = 12 * 60 * 60

    /// How many seconds a page may be served from cache, from its `#!c=<seconds>` header.
    ///
    /// Mirrors NomadNet's `Browser`: the header only counts as the very first bytes of the page,
    /// its value runs to the first `\n`, and a value that isn't an integer leaves the default in
    /// place. Zero or less means the page is not to be cached.
    public static func lifetime(of markup: String) -> Int {
        let header = "#!c=".utf8
        guard markup.utf8.starts(with: header) else { return defaultLifetime }
        let value = markup.utf8.dropFirst(header.count).prefix { $0 != UInt8(ascii: "\n") }
        return pythonInt(String(decoding: value, as: UTF8.self)) ?? defaultLifetime
    }

    /// What Python's `int()` makes of a decimal string, since that is what NomadNet reads the
    /// header with: surrounding whitespace ignored (which is what makes `\r\n` pages work), an
    /// optional sign, single underscores allowed between digits, and any Unicode decimal digit
    /// accepted. Python integers don't overflow; a value too large for `Int` is pinned to the
    /// nearest end instead.
    static func pythonInt(_ raw: String) -> Int? {
        var text = Substring(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        let negative = text.first == "-"
        if text.first == "-" || text.first == "+" { text = text.dropFirst() }
        var digits = ""
        for group in text.split(separator: "_", omittingEmptySubsequences: false) {
            guard !group.isEmpty else { return nil }
            for scalar in group.unicodeScalars {
                guard scalar.properties.generalCategory == .decimalNumber,
                      let value = scalar.properties.numericValue else { return nil }
                digits.append(String(Int(value)))
            }
        }
        guard let magnitude = Int(digits) else { return negative ? .min : .max }
        return negative ? -magnitude : magnitude
    }
}
