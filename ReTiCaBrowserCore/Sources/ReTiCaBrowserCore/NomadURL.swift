import Foundation

/// A page address on a NomadNet node: `<destination hash>:<path>`.
public struct NomadURL: Equatable, Hashable, Codable, Sendable {
    public static let defaultPath = "/page/index.mu"
    /// RNS truncated hash length, in bytes.
    public static let hashLength = 16

    public var destinationHash: Data
    public var path: String

    public init(destinationHash: Data, path: String = NomadURL.defaultPath) {
        self.destinationHash = destinationHash
        self.path = path.isEmpty ? NomadURL.defaultPath : path
    }

    public var string: String { "\(destinationHash.hex):\(path)" }

    public var isFile: Bool { path.hasPrefix("/file/") }

    /// What a link or the address bar resolved to.
    public struct Target: Equatable, Sendable {
        public var url: NomadURL
        /// `var_<key>` request entries carried in the link after a backtick (`url`k=v|k2=v2`).
        public var vars: [String: String]
    }

    public enum ParseError: Error, Equatable, Sendable {
        case malformed
        /// A link scheme this browser doesn't handle (lxmf@, rrc://, #anchors, partials).
        case unsupported(String)
    }

    /// Resolves a link target the way NomadNet's `Browser.handle_link` / `retrieve_url` do:
    /// `hash`, `hash:/path`, `:/path` (same node as `current`), optionally prefixed with
    /// `nomadnetwork.node@` / `nnn@`, optionally followed by `` `k=v|k2=v2 ``.
    public static func parse(_ raw: String, relativeTo current: Data?) -> Result<Target, ParseError> {
        var target = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if target.hasPrefix("<"), target.hasSuffix(">") { target = String(target.dropFirst().dropLast()) }
        if target.hasPrefix("#") { return .failure(.unsupported("in-page anchors")) }
        if target.hasPrefix("rrc://") { return .failure(.unsupported("rrc:// links")) }
        if target.hasPrefix("p:") { return .failure(.unsupported("partial links")) }

        let at = target.split(separator: "@", omittingEmptySubsequences: false)
        if at.count == 2 {
            switch at[0] {
            case "nomadnetwork.node", "nnn": target = String(at[1])
            case "lxmf", "lxmf.delivery", "lxm": return .failure(.unsupported("LXMF addresses"))
            default: return .failure(.unsupported("\(at[0])@ links"))
            }
        } else if at.count > 2 {
            return .failure(.malformed)
        }

        var vars: [String: String] = [:]
        let tick = target.split(separator: "`", omittingEmptySubsequences: false)
        if tick.count == 2 {
            target = String(tick[0])
            for entry in tick[1].split(separator: "|") {
                let kv = entry.split(separator: "=", omittingEmptySubsequences: false)
                if kv.count == 2 { vars[String(kv[0])] = String(kv[1]) }
            }
        } else if tick.count > 2 {
            return .failure(.malformed)
        }

        let hexLength = hashLength * 2
        let parts = target.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let hashPart = String(parts[0])
        let path = parts.count == 2 ? String(parts[1]) : NomadURL.defaultPath

        let hash: Data
        if hashPart.isEmpty {
            guard parts.count == 2, let current else { return .failure(.malformed) }
            hash = current
        } else {
            guard hashPart.count == hexLength, let parsed = Data(hex: hashPart) else { return .failure(.malformed) }
            hash = parsed
        }
        return .success(Target(url: NomadURL(destinationHash: hash, path: path), vars: vars))
    }

    /// The URL schemes the app claims from iOS. Keep in step with `CFBundleURLSchemes` in the
    /// app's Info.plist: iOS only delivers the schemes listed there.
    public static let deepLinkSchemes: Set<String> = ["nomadnetwork", "nomadnet", "reticulum", "rns", "reticabrwsr"]

    /// Resolves a link iOS handed to the app: one of `deepLinkSchemes`, then (with or without
    /// `//`) anything `parse(_:relativeTo:)` accepts as an absolute address, e.g.
    /// `nomadnetwork://<hash>:/page/index.mu`. Percent-encoding is undone first, since a URL
    /// can't carry the backtick and pipe of a `` `k=v|k2=v2 `` suffix literally.
    ///
    /// The colon between hash and path is optional here (`nomadnetwork://<hash>/page/index.mu`).
    /// To a URL that colon introduces an empty port, and Foundation drops it whenever it has to
    /// re-encode the link, which it does for any link holding a backtick, pipe or space.
    public static func parse(deepLink url: URL) -> Result<Target, ParseError> {
        let raw = url.absoluteString
        guard let colon = raw.firstIndex(of: ":") else { return .failure(.malformed) }
        let scheme = raw[..<colon].lowercased()
        guard deepLinkSchemes.contains(scheme) else { return .failure(.unsupported("\(scheme): links")) }
        var rest = raw[raw.index(after: colon)...]
        if rest.hasPrefix("//") { rest = rest.dropFirst(2) }
        guard var address = rest.removingPercentEncoding else { return .failure(.malformed) }

        // Put back a dropped colon: the path starts at the first slash, unless a colon already
        // marked it. Only the part before any `` ` `` is looked at; vars may hold either character.
        let head = address.prefix { $0 != "`" }
        if let slash = head.firstIndex(of: "/"), !head[..<slash].contains(":") {
            // A lone trailing slash (`scheme://<hash>/`) is no path at all.
            if address[slash...].hasPrefix("/`") || address[slash...] == "/" {
                address.remove(at: slash)
            } else {
                address.insert(":", at: slash)
            }
        }
        return parse(address, relativeTo: nil)
    }
}
