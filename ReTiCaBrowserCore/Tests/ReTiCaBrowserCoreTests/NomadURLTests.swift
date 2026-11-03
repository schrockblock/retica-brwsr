import Foundation
import Testing
@testable import ReTiCaBrowserCore

struct NomadURLTests {
    let hashHex = "00112233445566778899aabbccddeeff"
    var hash: Data { Data(hex: hashHex)! }
    let otherHex = "ffeeddccbbaa99887766554433221100"

    @Test func bareHashLoadsTheIndexPage() throws {
        let target = try NomadURL.parse(hashHex, relativeTo: nil).get()
        #expect(target.url == NomadURL(destinationHash: hash, path: "/page/index.mu"))
        #expect(target.vars.isEmpty)
    }

    @Test func hashWithPath() throws {
        let target = try NomadURL.parse("\(hashHex):/page/about.mu", relativeTo: nil).get()
        #expect(target.url.path == "/page/about.mu")
        #expect(target.url.destinationHash == hash)
    }

    @Test func emptyPathAfterColonIsTheIndex() throws {
        let target = try NomadURL.parse("\(hashHex):", relativeTo: nil).get()
        #expect(target.url.path == NomadURL.defaultPath)
    }

    @Test func leadingColonIsRelativeToTheCurrentNode() throws {
        let current = Data(hex: otherHex)!
        let target = try NomadURL.parse(":/page/x.mu", relativeTo: current).get()
        #expect(target.url == NomadURL(destinationHash: current, path: "/page/x.mu"))
    }

    @Test func relativeLinkWithoutACurrentNodeIsMalformed() {
        #expect(NomadURL.parse(":/page/x.mu", relativeTo: nil) == .failure(.malformed))
    }

    @Test func backtickSuffixCarriesVars() throws {
        let target = try NomadURL.parse("\(hashHex):/page/q.mu`user=bob|n=2", relativeTo: nil).get()
        #expect(target.url.path == "/page/q.mu")
        #expect(target.vars == ["user": "bob", "n": "2"])
    }

    @Test func nomadnetPrefixIsStripped() throws {
        #expect(try NomadURL.parse("nomadnetwork.node@\(hashHex):/page/a.mu", relativeTo: nil).get().url.path == "/page/a.mu")
        #expect(try NomadURL.parse("nnn@\(hashHex)", relativeTo: nil).get().url.destinationHash == hash)
    }

    @Test func lxmfAddressesAreUnsupported() {
        #expect(NomadURL.parse("lxmf@\(hashHex)", relativeTo: nil) == .failure(.unsupported("LXMF addresses")))
    }

    @Test func wrongLengthOrNonHexIsMalformed() {
        #expect(NomadURL.parse("abcd", relativeTo: nil) == .failure(.malformed))
        #expect(NomadURL.parse(String(repeating: "z", count: 32), relativeTo: nil) == .failure(.malformed))
    }

    @Test func angleBracketsAndWhitespaceAreTrimmed() throws {
        #expect(try NomadURL.parse("  <\(hashHex)>\n", relativeTo: nil).get().url.destinationHash == hash)
    }

    @Test func stringRoundTrips() throws {
        let url = NomadURL(destinationHash: hash, path: "/page/b.mu")
        #expect(try NomadURL.parse(url.string, relativeTo: nil).get().url == url)
    }
}
