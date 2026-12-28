import AgentRuntime
import BridgeProtocol
import BridgeTestSupport
import Foundation
import Testing
@testable import AgentCapabilities

private func message<B: BridgeBody>(_ op: OperationID, _ body: B) throws -> IncomingMessage {
    try OperationRegistry.v1.decode(BridgeJSON.encode(Envelope.request(op, body)))
}

private func context() -> RequestContext {
    RequestContext(principal: .device(UUID()), deviceID: UUID(), grants: [.mediaControl], requestID: UUID(), instanceID: UUID(), deadline: nil)
}

@Suite("Widget redesign: Sound Output, Now Playing, failed tests, catalog")
struct WidgetRedesignTests {
    // MARK: Audio outputs

    @Test func transportTypesMapToKindsAndDetails() {
        let cc = AudioOutput.fourCC
        #expect(AudioOutput.describe(transport: cc("bltn"), dataSource: cc("ispk")) == (.builtInSpeakers, "Built-in"))
        #expect(AudioOutput.describe(transport: cc("bltn"), dataSource: cc("hdpn")) == (.headphones, "Headphones"))
        #expect(AudioOutput.describe(transport: cc("blue"), dataSource: nil) == (.bluetooth, "Bluetooth"))
        #expect(AudioOutput.describe(transport: cc("hdmi"), dataSource: nil) == (.display, "HDMI"))
        #expect(AudioOutput.describe(transport: cc("usb "), dataSource: nil) == (.usb, "USB"))
        #expect(AudioOutput.describe(transport: cc("airp"), dataSource: nil) == (.airPlay, "AirPlay"))
        #expect(AudioOutput.describe(transport: 0, dataSource: nil) == (.other, "Other"))
        #expect(cc("bltn") == 0x626C_746E)   // kAudioDeviceTransportTypeBuiltIn
        #expect(AudioOutputKind.builtInSpeakers.symbol == "desktopcomputer" && AudioOutputKind.headphones.symbol == "headphones"
                && AudioOutputKind.display.symbol == "display" && AudioOutputKind.bluetooth.symbol == "hifispeaker")
    }

    @Test func outputRows() {
        let speakers = AudioOutput(id: "mac", name: "Mac Speakers", kind: .builtInSpeakers, detail: "Built-in", hasVolume: true, volume: 44.6)
        let row = speakers.row(currentID: "mac")
        #expect(row["id"] == .string("mac") && row["label"] == .string("Mac Speakers"))   // the level-1 picker's fields
        #expect(row["detail"] == .string("Built-in") && row["symbol"] == .string("desktopcomputer"))
        #expect(row["isCurrent"] == .bool(true) && row["hasVolume"] == .bool(true) && row["volume"] == .number(45))
        #expect(row["volumeNote"] == .string(""))

        let wall = AudioOutput(id: "wall", name: "Wall Display", kind: .display, detail: "HDMI")
        let fixed = wall.row(currentID: "mac")
        #expect(fixed["isCurrent"] == .bool(false) && fixed["hasVolume"] == .bool(false) && fixed["volume"] == nil)
        #expect(fixed["volumeNote"] == .string("Volume is set on Wall Display"))
    }

    @Test func volumeStateSaysWhereToSetIt() async {
        let wall = AudioOutput(id: "wall", name: "Wall Display", kind: .display, detail: "HDMI")
        let h = handler(FakeSystemControls(audio: AudioState(volume: nil, muted: nil, outputID: "wall", outputs: [wall])))
        let values = await h.values(for: "audio")
        #expect(values["audio.volumeControl"] == .rows([]))
        #expect(values["audio.volumeNote"] == .rows([["id": .string("wall"), "label": .string("Volume is set on Wall Display")]]))
        #expect(values["audio.volumeFixedText"] == .text("Volume is set on Wall Display"))

        let normal = await handler().values(for: "audio")
        guard case let .rows(control)? = normal["audio.volumeControl"] else { Issue.record("no volume row"); return }
        #expect(control.first?["volume"] == .number(50) && control.first?["muted"] == .bool(false))
        #expect(normal["audio.volumeNote"] == .rows([]) && normal["audio.volumeFixedText"] == .text(""))
    }

    @Test func deviceVolume() async throws {
        let controls = FakeSystemControls()
        let h = handler(controls)
        _ = try await h.handle(try message(.audioSetDeviceVolume, SetDeviceVolume(id: "buds", value: 70)), context: context())
        #expect(controls.calls == ["device volume buds 70"])
        await #expect(throws: WireError.self) {
            _ = try await h.handle(try message(.audioSetDeviceVolume, SetDeviceVolume(id: "buds", value: 170)), context: context())
        }
        let fixed = FakeSystemControls(audio: AudioState(volume: nil, muted: nil, outputID: "tv", outputs: [AudioOutput(id: "tv", name: "TV")]))
        do {
            _ = try await handler(fixed).handle(try message(.audioSetDeviceVolume, SetDeviceVolume(id: "tv", value: 10)), context: context())
            Issue.record("expected an error")
        } catch let error as WireError {
            #expect(error.code == .unsupported && error.message == "Volume is set on TV.")
        }
        #expect(h.policies.first { $0.op == .audioSetDeviceVolume }?.permission == .mediaControl)
    }

    @Test func nowPlayingState() async {
        let controls = FakeSystemControls()
        controls.playing = NowPlaying(title: "Harbour Lights", artist: "The Night Ferry", app: "com.apple.Music", playing: true)
        // The song is read in the background (decision log "Now Playing never
        // blocks"): the first answer comes before it, the next ones have it.
        let h = handler(controls)
        var values = await h.values(for: "media")
        for _ in 0..<200 where values["media.hasSong"] != .bool(true) {
            try? await Task.sleep(for: .milliseconds(10))
            values = await h.values(for: "media")
        }
        #expect(values["media.title"] == .text("Harbour Lights") && values["media.artist"] == .text("The Night Ferry"))
        #expect(values["media.app"] == .text("Music") && values["media.playing"] == .bool(true))
        let nothing = await handler().values(for: "media")
        #expect(nothing["media.title"] == .text("Not Playing") && nothing["media.artist"] == .text(""))
    }

    // MARK: Failed tests

    @Test func failuresAreParsedWithMessages() throws {
        let url = try #require(Bundle.module.url(forResource: "xcresult-summary-failures", withExtension: "json", subdirectory: "Fixtures"))
        let run = try #require(TestResults.parse(try Data(contentsOf: url)))
        #expect(run.title == "Harbor" && run.failed == 2 && run.total == 216)
        #expect(run.failures == [
            TestFailure(name: "testReconnectAfterSleep", target: "HarborTests", message: "Timed out after 10 s waiting for the connection."),
            TestFailure(name: "testRejectsExpiredCode", target: "HarborTests", message: "Expected an expired-code error, but pairing went ahead."),
        ])
        let rows = DeveloperHandler.failureRows([run])
        #expect(rows.count == 2)
        #expect(rows[0]["project"] == .string("Harbor") && rows[0]["name"] == .string("testReconnectAfterSleep")
                && rows[0]["message"] == .string("Timed out after 10 s waiting for the connection."))
        #expect(DeveloperHandler.resultRow(run)["failedOfTotal"] == .string("2 of 216 failed"))
    }

    @Test func oldSummariesWithoutFailuresStillParse() throws {
        let url = try #require(Bundle.module.url(forResource: "xcresult-summary", withExtension: "json", subdirectory: "Fixtures"))
        let run = try #require(TestResults.parse(try Data(contentsOf: url)))
        #expect(run.failures.isEmpty && run.failed == 2)
    }

    // MARK: Catalog

    @Test func widgetsCarryTheirMetadataAndValidate() throws {
        let widgets = ControlWidgets.all + DeveloperWidgets.all
        #expect(Set(widgets.map(\.id)).count == widgets.count)
        for widget in widgets {
            #expect(widget.summary?.isEmpty == false && widget.symbol?.isEmpty == false && widget.sizes?.isEmpty == false, "\(widget.id)")
            for key in widget.layouts?.keys ?? [:].keys { #expect(WidgetSize(rawValue: key) != nil, "\(widget.id): \(key)") }
        }
        #expect(ControlWidgets.media.title == "Now Playing" && ControlWidgets.media.offeredSizes == [.small, .medium])
        #expect(ControlWidgets.output.id == "audio.output" && ControlWidgets.output.offeredSizes == [.small, .medium])

        let data = try JSONEncoder().encode(WidgetCatalog(catalogVersion: 1, widgets: widgets))
        let report = CatalogLoader.load(data, rendererLevel: ProtocolVersion.rendererLevel)
        #expect(report.catalogError == nil)
        for widget in report.widgets {
            guard case .ready = widget.status else { Issue.record("\(widget.id): \(widget.status)"); continue }
            #expect(!widget.warnings.contains { $0.contains("ignored") }, "\(widget.id): \(widget.warnings)")
        }
    }
}
