import BridgeProtocol
import Foundation
import Testing
@testable import CompanionStore

@Test func moduleIsLinked() { #expect(CompanionStoreModule.name == "CompanionStore") }

@Test func cacheRoundTripPerMac() async {
    let cache = CompanionCache(folder: FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)"))
    let mac = UUID(), other = UUID()
    let dashboard = Dashboard(name: "Desk", pages: [DashboardPage(name: "Main")])
    cache.update(mac) { $0.dashboards = [dashboard]; $0.catalogVersion = 7; $0.catalogDefinition = "{}" }
    #expect(await cache.load(mac)?.dashboards == [dashboard])
    #expect(await cache.load(mac)?.catalogVersion == 7)
    #expect(await cache.load(other) == nil)
    cache.remove(mac)
    #expect(await cache.load(mac) == nil)
}
