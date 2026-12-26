import XCTest
@testable import Allie

final class LiveActivitySlotTests: XCTestCase {
    private func activity(_ id: String, priority: Int, seconds: TimeInterval = 0) -> NotchLiveActivity {
        NotchLiveActivity(id: id, title: id, priority: priority, updatedAt: Date(timeIntervalSince1970: seconds))
    }

    func testOneTwoThreeFourActivitiesLayout() {
        let converter = activity("converter", priority: LiveActivityPriority.converter, seconds: 1)
        let timer = activity("timer", priority: LiveActivityPriority.timer, seconds: 2)
        let music = activity("music", priority: LiveActivityPriority.media, seconds: 3)
        let ext = activity("ext", priority: LiveActivityPriority.extensionActivity, seconds: 4)

        // 1 activity: main only
        let s1 = LiveActivitySlotLayout.resolve(activities: [music])
        XCTAssertEqual(s1.main?.id, "music")
        XCTAssertNil(s1.right)
        XCTAssertNil(s1.left)

        // 2 activities: highest in main, second on right
        let s2 = LiveActivitySlotLayout.resolve(activities: [music, timer])
        XCTAssertEqual(s2.main?.id, "timer")
        XCTAssertEqual(s2.right?.id, "music")
        XCTAssertNil(s2.left)

        // 3 activities: main, right, left
        let s3 = LiveActivitySlotLayout.resolve(activities: [music, timer, converter])
        XCTAssertEqual(s3.main?.id, "converter")
        XCTAssertEqual(s3.right?.id, "timer")
        XCTAssertEqual(s3.left?.id, "music")

        // 4 activities: max 2 bubbles, 4th waits
        let s4 = LiveActivitySlotLayout.resolve(activities: [ext, music, timer, converter])
        XCTAssertEqual(s4.main?.id, "converter")
        XCTAssertEqual(s4.right?.id, "timer")
        XCTAssertEqual(s4.left?.id, "music")
    }

    func testStickySidesWhenEndingInDifferentOrders() {
        let converter = activity("converter", priority: LiveActivityPriority.converter)
        let timer = activity("timer", priority: LiveActivityPriority.timer)
        let music = activity("music", priority: LiveActivityPriority.media)
        let ext = activity("ext", priority: LiveActivityPriority.extensionActivity)

        // Start with converter (main), timer (right), music (left), ext (waiting).
        // End right (timer): music MUST stay on left; ext moves up into freed right slot.
        let afterEndRight = LiveActivitySlotLayout.resolve(
            activities: [converter, music, ext],
            previousRightID: "timer",
            previousLeftID: "music"
        )
        XCTAssertEqual(afterEndRight.main?.id, "converter")
        XCTAssertEqual(afterEndRight.left?.id, "music")
        XCTAssertEqual(afterEndRight.right?.id, "ext")

        // End left (music): timer MUST stay on right; ext moves up into freed left slot.
        let afterEndLeft = LiveActivitySlotLayout.resolve(
            activities: [converter, timer, ext],
            previousRightID: "timer",
            previousLeftID: "music"
        )
        XCTAssertEqual(afterEndLeft.main?.id, "converter")
        XCTAssertEqual(afterEndLeft.right?.id, "timer")
        XCTAssertEqual(afterEndLeft.left?.id, "ext")

        // End main (converter): timer promotes to main, music stays on left, ext fills right.
        let afterEndMain = LiveActivitySlotLayout.resolve(
            activities: [timer, music, ext],
            previousRightID: "timer",
            previousLeftID: "music"
        )
        XCTAssertEqual(afterEndMain.main?.id, "timer")
        XCTAssertEqual(afterEndMain.left?.id, "music")
        XCTAssertEqual(afterEndMain.right?.id, "ext")
    }

    @MainActor
    func testFocusingBubbleMovesItToMainAndKeepsSides() {
        let model = IslandModel()
        model.liveActivities = [
            activity("converter", priority: LiveActivityPriority.converter),
            activity("timer", priority: LiveActivityPriority.timer),
            activity("music", priority: LiveActivityPriority.media),
        ]
        let initial = model.liveActivitySlots
        model.commitBubbleSlots(initial)
        XCTAssertEqual(initial.main?.id, "converter")
        XCTAssertEqual(initial.right?.id, "timer")
        XCTAssertEqual(initial.left?.id, "music")

        // Click left bubble (music): music -> main, converter -> left, timer stays on right.
        model.focusLiveActivity("music")
        let afterFocus = model.liveActivitySlots
        XCTAssertEqual(afterFocus.main?.id, "music")
        XCTAssertEqual(afterFocus.right?.id, "timer")
        XCTAssertEqual(afterFocus.left?.id, "converter")
    }

    func testBubblesDisabledSuppressesBothSides() {
        let slots = LiveActivitySlotLayout.resolve(
            activities: [
                activity("a", priority: 500),
                activity("b", priority: 400),
                activity("c", priority: 300),
            ],
            showsBubbles: false
        )
        XCTAssertEqual(slots.main?.id, "a")
        XCTAssertNil(slots.right)
        XCTAssertNil(slots.left)
    }

    @MainActor
    func testTemporaryActivityOverridesMainWithoutOccupyingBubble() {
        let model = IslandModel()
        model.liveActivities = [
            activity("timer", priority: LiveActivityPriority.timer),
            activity("music", priority: LiveActivityPriority.media),
        ]
        model.temporaryLiveActivity = activity("done", priority: LiveActivityPriority.alert)
        XCTAssertEqual(model.primaryLiveActivity?.id, "done")
        XCTAssertEqual(model.liveActivitySlots.right?.id, "music")
        XCTAssertNil(model.liveActivitySlots.left)
    }
}
