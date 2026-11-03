import Foundation
import ReTiCA
import Testing
@testable import ReTiCaBrowserCore

struct FormStateTests {
    let doc = MicronParser.parse("""
    `<user`alice>
    `<msg`>
    `<?|tag|a|*`A> `<?|tag|b`B> `<?|tag|c|*`C>
    `<^|size|S`Small> `<^|size|L|*`Large>
    """)

    @Test func initialValuesComeFromTheDocument() {
        let form = FormState(document: doc)
        #expect(form.text == ["user": "alice", "msg": ""])
        #expect(form.radio == ["size": "L"])
        #expect(form.checked == [.init(name: "tag", value: "a"), .init(name: "tag", value: "c")])
    }

    @Test func linkWithoutFieldsSendsNothing() {
        #expect(FormState(document: doc).requestData(for: MicronLink(target: ":/x"), urlVars: [:]) == nil)
    }

    @Test func starSubmitsEveryControl() {
        var form = FormState(document: doc)
        form.text["msg"] = "hi"
        let data = form.requestData(for: MicronLink(target: ":/x", fields: ["*"]), urlVars: [:])
        #expect(data == ["field_user": "alice", "field_msg": "hi", "field_tag": "a,c", "field_size": "L"])
    }

    @Test func namedFieldsAndVars() {
        let form = FormState(document: doc)
        let data = form.requestData(for: MicronLink(target: ":/x", fields: ["user", "page=2"]), urlVars: ["q": "z"])
        #expect(data == ["field_user": "alice", "var_page": "2", "var_q": "z"])
    }

    @Test func urlVarsAloneStillSendAMap() {
        let data = FormState().requestData(for: MicronLink(target: ":/x"), urlVars: ["a": "1"])
        #expect(data == ["var_a": "1"])
    }

    @Test func encodeNilIsEmptySoTheRequestCarriesNil() {
        #expect(FormState.encode(nil).isEmpty)
    }

    @Test func encodeIsAStringMap() {
        let encoded = FormState.encode(["b": "2", "a": "1"])
        #expect(MsgPack.decodeValue(encoded) == .map([.init("a", .string("1")), .init("b", .string("2"))]))
    }
}
