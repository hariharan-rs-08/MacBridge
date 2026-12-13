import XCTest

/// Checks the two "mute" behaviours of the S5 gallery:
/// 1. The Mute switch in the Media widget flips and logs audio.setMute.
/// 2. Withdrawing the operation ("Mac offers Mute" off) disables that switch.
@MainActor
final class MuteUITests: XCTestCase {
    private func waitUntil(_ format: String, _ element: XCUIElement, _ message: String) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 5), .completed, message)
    }

    func testMuteSwitchAndOperationAvailability() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-scrollTo", "widgets"]
        app.launch()

        let mute = app.switches["Mute"]
        XCTAssertTrue(mute.waitForExistence(timeout: 10), "Mute switch not found")
        XCTAssertEqual(mute.value as? String, "0", "Mute should start off")
        XCTAssertTrue(mute.isEnabled, "Mute should start enabled")

        // 1. Flip Mute: the switch turns on and the action is logged.
        scrollUntilHittable(mute, in: app)
        mute.switches.firstMatch.tap()
        waitUntil("value == '1'", mute, "Mute did not turn on")
        let logged = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'audio.setMute {muted: true}'")).firstMatch
        XCTAssertTrue(logged.waitForExistence(timeout: 5), "audio.setMute was not logged")

        // 2. The Mac stops offering audio.setMute: the switch is disabled.
        let offers = app.switches["Mac offers Mute"]
        XCTAssertTrue(offers.waitForExistence(timeout: 5), "Mac offers Mute switch not found")
        scrollUntilHittable(offers, in: app, up: true)
        offers.switches.firstMatch.tap()
        waitUntil("value == '0'", offers, "Mac offers Mute did not turn off")
        waitUntil("isEnabled == false", mute, "Mute was not disabled when the Mac stopped offering it")

        // And back on: enabled again.
        offers.switches.firstMatch.tap()
        waitUntil("isEnabled == true", mute, "Mute was not enabled again")
    }

    /// On an iPhone the controls can be off-screen; swipe until reachable.
    private func scrollUntilHittable(_ element: XCUIElement, in app: XCUIApplication, up: Bool = false) {
        var attempts = 0
        while !element.isHittable && attempts < 10 {
            up ? app.swipeDown() : app.swipeUp()
            attempts += 1
        }
    }
}
