import BridgeProtocol
import CoreGraphics
import Foundation
import Testing
@testable import CompanionHost

/// The dashboard edits behind edit mode (S08) and the resize handle's
/// snapping (S08Resize, S08ResizeL).
@MainActor
struct DashboardEditingTests {
    private func widgets(_ count: Int) -> [DashboardWidget] {
        (0..<count).map { DashboardWidget(kind: "w\($0)", size: .small) }
    }

    @Test func moveToIndexKeepsTheOthersInOrder() {
        var list = widgets(4)
        let moving = list[0].id
        DashboardsModel.move(moving, to: 2, in: &list)
        #expect(list.map(\.kind) == ["w1", "w2", "w0", "w3"])
        DashboardsModel.move(moving, to: 99, in: &list)
        #expect(list.last?.id == moving)
        DashboardsModel.move(moving, to: -5, in: &list)
        #expect(list.first?.id == moving)
    }

    @Test func moveBeforeATargetOrToTheEnd() {
        var list = widgets(4)
        DashboardsModel.move(list[3].id, before: list[1].id, in: &list)
        #expect(list.map(\.kind) == ["w0", "w3", "w1", "w2"])
        DashboardsModel.move(list[0].id, before: nil, in: &list)
        #expect(list.map(\.kind) == ["w3", "w1", "w2", "w0"])
        let before = list
        DashboardsModel.move(list[1].id, before: list[1].id, in: &list)
        #expect(list == before)
    }

    @Test func pagesMoveAndTheOnlyPageIsReplaced() {
        var pages = [DashboardPage(name: "A"), DashboardPage(name: "B"), DashboardPage(name: "C")]
        DashboardsModel.movePage(at: 0, to: 1, in: &pages)
        #expect(pages.map(\.name) == ["B", "A", "C"])
        DashboardsModel.movePage(at: 2, to: 3, in: &pages)
        #expect(pages.map(\.name) == ["B", "A", "C"])
        DashboardsModel.deletePage(at: 1, in: &pages)
        #expect(pages.map(\.name) == ["B", "C"])

        var only = [DashboardPage(name: "Main", widgets: widgets(2))]
        DashboardsModel.deletePage(at: 0, in: &only)
        #expect(only.count == 1)
        #expect(only[0].name == "Page 1")
        #expect(only[0].widgets.isEmpty)
    }

    @Test func widgetUpdatesFindTheWidgetOnAnyPage() {
        var dashboard = Dashboard(name: "D", pages: [DashboardPage(name: "A", widgets: widgets(1)),
                                                     DashboardPage(name: "B", widgets: widgets(2))])
        let id = dashboard.pages[1].widgets[1].id
        DashboardsModel.updateWidget(id, in: &dashboard) { $0.size = .large }
        #expect(dashboard.pages[1].widgets[1].size == .large)
        DashboardsModel.updateWidget(id, in: &dashboard) { $0.configuration["warnBelow"] = .number(50) }
        #expect(dashboard.pages[1].widgets[1].configuration["warnBelow"] == .number(50))
        DashboardsModel.updateWidget(id, in: &dashboard, { _ in }, remove: true)
        #expect(dashboard.pages[1].widgets.count == 1)
        #expect(dashboard.pages[0].widgets.count == 1)
    }

    /// Not connected: each change still shows at once (the save is refused
    /// with the "Connect to the Mac" notice).
    @Test func modelEditsApplyLocally() async throws {
        let model = DashboardsModel()  // no Mac: nothing is cached
        model.loadDemo()
        let first = try #require(model.page?.widgets.first)

        await model.setSize(first.id, to: .small)
        #expect(model.page?.widgets.first?.size == .small)

        await model.setConfiguration(widgetID: first.id, values: ["volume": .string("backup")])
        #expect(model.page?.widgets.first?.configuration["volume"] == .string("backup"))

        await model.moveWidget(first.id, to: 1)
        #expect(model.page?.widgets.last?.id == first.id)

        await model.addWidget(kind: "disk.overview", size: .small)
        #expect(model.page?.widgets.last?.kind == "disk.overview")
        #expect(model.page?.widgets.last?.size == .small)

        await model.movePage(by: 1)
        #expect(model.selectedPage == 1)
        #expect(model.page?.name == "Activity")
        await model.movePage(by: 1)
        #expect(model.selectedPage == 1)

        #expect(model.notice == DashboardsModel.connectNotice)
    }

    @Test func aFullPageRefusesAnotherWidget() async {
        let model = DashboardsModel()  // no Mac: nothing is cached
        model.loadDemo()
        for _ in 0..<(Dashboard.maxWidgetsPerPage - 2) { await model.addWidget(kind: "cpu.overview") }
        #expect(model.page?.widgets.count == Dashboard.maxWidgetsPerPage)
        await model.addWidget(kind: "cpu.overview")
        #expect(model.page?.widgets.count == Dashboard.maxWidgetsPerPage)
        #expect(model.notice == DashboardsModel.fullPageNotice)
    }
}

/// The resize handle (S08Resize, S08ResizeL), on the design's iPhone grid:
/// 370 pt wide, 2 columns, 12 pt apart, cards 172 pt tall and large 340 pt.
struct ResizeSnappingTests {
    let phone = ResizeSnapping.Grid(columns: 2, width: 370, spacing: 12, rowHeight: 172, largeHeight: 340)
    let pad = ResizeSnapping.Grid(columns: 4, width: 760, spacing: 16, rowHeight: 212, largeHeight: 340)
    let all: [WidgetSize] = [.small, .medium, .large]

    @Test func spansAndFrames() {
        #expect(phone.columnWidth == 179)
        #expect(phone.span(of: .small) == 1)
        #expect(phone.span(of: .medium) == 2)
        #expect(phone.span(of: .large) == 2)
        #expect(phone.width(of: .medium) == 370)
        #expect(pad.span(of: .large) == 4)
        #expect(pad.width(of: .large) == 760)
        let one = ResizeSnapping.Grid(columns: 1, width: 370, spacing: 12, rowHeight: 172, largeHeight: 340)
        #expect(one.span(of: .medium) == 1)
    }

    @Test func pullingSidewaysMakesSmallMedium() {
        let start = phone.frame(of: .small)
        // S08Resize: the corner pulled to 306 pt wide.
        #expect(ResizeSnapping.size(for: CGSize(width: 127, height: 0), from: .small, startFrame: start,
                                    offered: [.small, .medium], in: phone) == .medium)
        // A little way only: stays small.
        #expect(ResizeSnapping.size(for: CGSize(width: 60, height: 0), from: .small, startFrame: start,
                                    offered: [.small, .medium], in: phone) == .small)
    }

    @Test func onIPhonePullingDownMakesMediumLarge() {
        let start = phone.frame(of: .medium)
        // S08ResizeL: pulled down to 308 pt.
        #expect(ResizeSnapping.size(for: CGSize(width: 0, height: 136), from: .medium, startFrame: start,
                                    offered: all, in: phone) == .large)
        // Width alone can't make it large on iPhone.
        #expect(ResizeSnapping.size(for: CGSize(width: 80, height: 0), from: .medium, startFrame: start,
                                    offered: all, in: phone) == .medium)
        // A widget without large stays medium.
        #expect(ResizeSnapping.size(for: CGSize(width: 0, height: 160), from: .medium, startFrame: start,
                                    offered: [.small, .medium], in: phone) == .medium)
    }

    @Test func pushingUpAndInReturnsToSmall() {
        let start = phone.frame(of: .large)
        #expect(ResizeSnapping.size(for: CGSize(width: -190, height: -168), from: .large, startFrame: start,
                                    offered: all, in: phone) == .small)
    }

    @Test func onIPadWidthDecides() {
        let start = pad.frame(of: .medium)
        #expect(ResizeSnapping.size(for: CGSize(width: 360, height: 0), from: .medium, startFrame: start,
                                    offered: all, in: pad) == .large)
        #expect(ResizeSnapping.size(for: CGSize(width: -190, height: 0), from: .medium, startFrame: start,
                                    offered: all, in: pad) == .small)
    }

    @Test func hysteresisKeepsTheCurrentSizeNearTheMiddle() {
        let start = phone.frame(of: .small)
        // Halfway between small (179) and medium (370) is 274.5 wide.
        let middle = CGSize(width: 96, height: 0)
        #expect(ResizeSnapping.size(for: middle, from: .small, startFrame: start, current: .small,
                                    offered: [.small, .medium], in: phone) == .small)
        #expect(ResizeSnapping.size(for: middle, from: .small, startFrame: start, current: .medium,
                                    offered: [.small, .medium], in: phone) == .medium)
    }

    @Test func aTallerCardKeepsItsExtraHeight() {
        // A medium card drawn 196 pt tall (Open Apps): 24 pt down isn't large.
        let start = CGSize(width: 370, height: 196)
        #expect(ResizeSnapping.size(for: CGSize(width: 0, height: 24), from: .medium, startFrame: start,
                                    offered: all, in: phone) == .medium)
    }

    @Test func theLiveFrameResistsPastTheEnds() {
        let start = phone.frame(of: .small)
        let frame = ResizeSnapping.liveFrame(for: CGSize(width: 400, height: -100), startFrame: start, start: .small,
                                             offered: [.small, .medium], in: phone)
        #expect(frame.width == 370)
        #expect(frame.height == 152)
        let free = ResizeSnapping.liveFrame(for: CGSize(width: 50, height: 0), startFrame: start, start: .small,
                                            offered: [.small, .medium], in: phone)
        #expect(free == CGSize(width: 229, height: 172))
    }

    @Test func stepsGoThroughTheOfferedSizes() {
        #expect(ResizeSnapping.step(from: .small, by: 1, offered: all) == .medium)
        #expect(ResizeSnapping.step(from: .large, by: 1, offered: all) == nil)
        #expect(ResizeSnapping.step(from: .medium, by: -1, offered: [.medium, .large]) == nil)
        #expect(ResizeSnapping.step(from: .small, by: 1, offered: [.small, .large]) == .large)
    }
}
