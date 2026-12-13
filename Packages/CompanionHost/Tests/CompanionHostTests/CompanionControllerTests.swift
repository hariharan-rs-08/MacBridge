import BridgeCore
import BridgeProtocol
import BridgeSecurity
import BridgeTestSupport
import CompanionSession
import Foundation
import Testing
@testable import CompanionHost

@MainActor
func companionDependencies(macs: InMemoryPairedMacStore = InMemoryPairedMacStore()) -> CompanionController.Dependencies {
    let identities = InMemoryIdentityStore(order: [.device])
    return CompanionController.Dependencies(
        macs: macs,
        identity: { try identities.load(label: "device") ?? identities.create(label: "device", commonName: "Test", preferSecureEnclave: true) },
        device: DeviceInfo(name: "Test iPhone", platform: "iOS", model: "iPhone18,2"),
        appVersion: "0.1.0", discovery: false).withTemporaryCache()
}

@Suite("CompanionController")
@MainActor
struct CompanionControllerTests {
    @Test func noMacShowsWelcome() async {
        let controller = CompanionController(dependencies: companionDependencies())
        await controller.launch()
        #expect(controller.screen == .welcome)
    }

    @Test(arguments: ["hello", "https://example.com", "macbridge://pair?v=9"])
    func notAPairingCode(_ text: String) {
        let controller = CompanionController(dependencies: companionDependencies())
        controller.handleScanned(text)
        #expect(controller.screen == .pairingProblem(.notAPairingCode))
    }

    @Test func publicAddressIsRefused() {
        let controller = CompanionController(dependencies: companionDependencies())
        let payload = PairingPayload(macName: "Mac", agentID: UUID(), agentPin: TestIdentities.load(.agent).pin,
                                     hosts: ["192.168.1.2"], port: 47800, code: .random())
        let link = payload.url.absoluteString.replacingOccurrences(of: "192.168.1.2", with: "8.8.8.8")
        controller.handleScanned(link)
        #expect(controller.screen == .pairingProblem(.addressNotAllowed))
    }

    @Test func pairingErrorsMapToTheUXMessages() {
        #expect(CompanionController.problem(for: .refused(.pairRejected), macName: "M") == .rejected)
        #expect(CompanionController.problem(for: .refused(.pairCodeInvalid), macName: "M") == .expired)
        #expect(CompanionController.problem(for: .refused(.rateLimited), macName: "M") == .rateLimited)
        #expect(CompanionController.problem(for: .wrongMac, macName: "M") == .wrongMac)
        #expect(CompanionController.problem(for: .unreachable, macName: "Studio") == .unreachable(macName: "Studio"))
    }

    @Test func connectionStatesMapToScreens() {
        #expect(CompanionController.macScreen(for: .connected(.usb)) == .connected(.usb))
        #expect(CompanionController.macScreen(for: .reconnecting(attempt: 2)) == .reconnecting)
        #expect(CompanionController.macScreen(for: .macUnavailable(.sleeping)) == .unavailable(.sleeping))
        #expect(CompanionController.macScreen(for: .failed(.unreachable)) == .unreachable)
        #expect(CompanionController.macScreen(for: .failed(.versionUnsupported)) == .updateNeeded(.unknown))
        #expect(CompanionController.macScreen(for: .identityChanged) == .identityChanged)
        #expect(CompanionController.macScreen(for: .unpaired) == .removed)
        #expect(CompanionController.macScreen(for: .suspended) == .backgrounded)
    }

    @Test func everyProblemHasAMessage() {
        let all: [CompanionController.PairingProblem] = [.notAPairingCode, .expired, .rejected, .wrongMac, .addressNotAllowed,
                                                         .unreachable(macName: "M"), .rateLimited, .other("x")]
        #expect(all.allSatisfy { !$0.message.isEmpty })
    }
}

@Test func updateAdvice() {
    #expect(UpdateAdvice.advise(companion: 1...1, agentMin: 2, agentMax: 3) == .updateCompanion)
    #expect(UpdateAdvice.advise(companion: 3...4, agentMin: 1, agentMax: 2) == .updateMac)
    #expect(UpdateAdvice.advise(companion: 1...2, agentMin: nil, agentMax: nil) == .unknown)
}

@MainActor
@Test func companionDiagnostics() async {
    let controller = CompanionController(dependencies: companionDependencies())
    await controller.launch()
    controller.showForDemo(.mac(.connected(.wifi)))
    controller.widgets.loadDemo()
    let report = await CompanionDiagnostics.report(controller, systemVersion: "iOS 18.0", model: "iPhone18,2")
    #expect(report.contains("MacBridge for iPhone and iPad 0.1.0"))
    #expect(report.contains("cpu.overview: ready"))
    #expect(!report.contains(controller.mac!.agentPin.rawValue))
}
