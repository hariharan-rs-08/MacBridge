import Foundation
import Network
import Testing
@testable import BridgeDiscovery

@Suite("ServiceAdvert")
struct ServiceAdvertTests {
    @Test func roundTrip() {
        let advert = ServiceAdvert(agentID: UUID(), protocolMin: 1, protocolMax: 2)
        #expect(ServiceAdvert(advert.txtRecord) == advert)
    }

    @Test func carriesNothingElse() {
        let record = ServiceAdvert(agentID: UUID(), protocolMin: 1, protocolMax: 1).txtRecord
        #expect(Set(record.dictionary.keys) == ["v", "id", "pv"])
    }

    @Test(arguments: [
        ["v": "2", "id": UUID().uuidString, "pv": "1-1"],
        ["v": "1", "id": "not-a-uuid", "pv": "1-1"],
        ["v": "1", "id": UUID().uuidString, "pv": "3-1"],
        ["v": "1", "id": UUID().uuidString, "pv": "0-1"],
        ["v": "1", "id": UUID().uuidString, "pv": "1"],
        ["v": "1", "id": UUID().uuidString],
    ])
    func malformedRecordsAreIgnored(_ fields: [String: String]) {
        var record = NWTXTRecord()
        for (key, value) in fields { record[key] = value }
        #expect(ServiceAdvert(record) == nil)
    }

    @Test func policyDeniedIsRecognised() {
        #expect(MacBrowser.isPolicyDenied(.dns(-65570)))
        #expect(!MacBrowser.isPolicyDenied(.dns(-65537)))
        #expect(!MacBrowser.isPolicyDenied(.posix(.ECONNREFUSED)))
    }
}
