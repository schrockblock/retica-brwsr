import Foundation
import ReTiCA

/// The values of a page's form controls, and the request data a link submits from them.
public struct FormState: Equatable, Sendable {
    public struct CheckKey: Hashable, Sendable {
        public var name: String
        public var value: String
        public init(name: String, value: String) { self.name = name; self.value = value }
    }

    public var text: [String: String] = [:]
    /// Radio group name → selected value.
    public var radio: [String: String] = [:]
    public var checked: Set<CheckKey> = []
    /// Control order, so checkbox values join in document order like NomadNet's.
    var order: [MicronElement] = []

    public init() {}

    public init(document: MicronDocument) {
        for element in document.lines.flatMap(\.elements) {
            switch element {
            case let .field(f):
                text[f.name] = f.initial
                order.append(element)
            case let .checkbox(c):
                if c.checked { checked.insert(CheckKey(name: c.name, value: c.value)) }
                order.append(element)
            case let .radio(r):
                if r.checked { radio[r.name] = r.value }
                order.append(element)
            case .text:
                break
            }
        }
    }

    /// NomadNet `Browser.handle_link` + `retrieve_url`: `var_<k>` for each `k=v` in the link's
    /// field list and in the URL's backtick suffix, `field_<name>` for each named control (or all
    /// with `*`). Nil when there is nothing to send (the request then carries msgpack nil).
    public func requestData(for link: MicronLink, urlVars: [String: String]) -> [String: String]? {
        var data: [String: String]?
        if !link.fields.isEmpty {
            var d: [String: String] = [:]
            var names: Set<String> = []
            for entry in link.fields {
                if entry.contains("=") {
                    let kv = entry.split(separator: "=", omittingEmptySubsequences: false)
                    if kv.count == 2 { d["var_" + kv[0]] = String(kv[1]) }
                } else {
                    names.insert(entry)
                }
            }
            let all = names.contains("*")
            for element in order {
                switch element {
                case let .field(f) where all || names.contains(f.name):
                    d["field_" + f.name] = text[f.name] ?? ""
                case let .radio(r) where all || names.contains(r.name):
                    if radio[r.name] == r.value { d["field_" + r.name] = r.value }
                case let .checkbox(c) where all || names.contains(c.name):
                    guard checked.contains(CheckKey(name: c.name, value: c.value)) else { break }
                    let key = "field_" + c.name
                    if let existing = d[key], !existing.isEmpty { d[key] = existing + "," + c.value } else { d[key] = c.value }
                default:
                    break
                }
            }
            data = d
        }
        if !urlVars.isEmpty {
            var d = data ?? [:]
            for (k, v) in urlVars { d["var_" + k] = v }
            data = d
        }
        return data
    }

    /// The `data` argument for `sendRequestOverLink`: a msgpack map, or empty for nil.
    public static func encode(_ data: [String: String]?) -> Data {
        guard let data else { return Data() }
        let pairs = data.keys.sorted().map { MsgPackValue.Pair($0, .string(data[$0]!)) }
        return MsgPack.encode(.map(pairs))
    }
}
