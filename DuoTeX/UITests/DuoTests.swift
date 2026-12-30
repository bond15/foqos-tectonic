import XCTest

final class DuoTests: XCTestCase {
    @MainActor
    func testUnfoldedWorkspaceAndPresentation() throws {
        let app = XCUIApplication()
        let fixture = try XCTUnwrap(Bundle(for: DuoTests.self).url(forResource: "Spread", withExtension: "tex"))
        app.launchEnvironment["DUOTEX_TEST_SOURCE"] = try String(contentsOf: fixture, encoding: .utf8)
        app.launch()

        func capture(_ name: String) {
            let screenshot = XCUIScreen.main.screenshot()
            let attachment = XCTAttachment(screenshot: screenshot)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
            print("CAPTURE \(name) • \(app.frame) • \(screenshot.image.size)")
        }
        func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        func settle(_ seconds: TimeInterval = 1) { Thread.sleep(forTimeInterval: seconds) }
        defer { if testRun?.failureCount ?? 0 > 0 { print(app.debugDescription) } }
        let hinge = try XCTUnwrap(XCUIDevice.shared.hinge)
        hinge.angle = .pi
        settle(2)
        capture("Open")
        XCTAssertGreaterThan(app.frame.width, 800)
        XCTAssertTrue(button("toggleEditor").waitForExistence(timeout: 10))
        XCTAssertTrue(button("Compile").waitForExistence(timeout: 5))
        button("Compile").tap()
        let show = button("presentDeck")
        guard show.waitForExistence(timeout: 85) else {
            if button("Build log").exists { button("Build log").tap(); settle() }
            capture("Diagnostics")
            XCTFail("The compiler did not produce a spread.")
            return
        }
        settle()
        capture("Workspace")
        let editor = element("sourceEditor")
        XCTAssertTrue(editor.exists)
        let originalHeight = editor.frame.height
        button("toggleFocus").tap()
        settle()
        capture("Focus")
        XCTAssertFalse(button("toggleEditor").exists)
        XCTAssertFalse(element("buildStatus").exists)
        XCTAssertFalse(element("projectMenu").exists)
        XCTAssertGreaterThan(editor.frame.height, originalHeight + 60)
        XCTAssertLessThan(editor.frame.midX, app.frame.midX)
        XCTAssertGreaterThan(show.frame.midX, app.frame.midX)
        show.tap()
        settle(1.5)
        capture("PresenterStart")
        let next = button("Next slide")
        guard next.waitForExistence(timeout: 8) else { XCTFail("Missing advance button"); return }
        let notes = element("speakerNotes"), slide = element("currentSlide")
        let oldPosition = element("slidePosition").label
        if next.isEnabled { next.tap() } else { button("Previous slide").tap(); button("Start timer").tap() }
        settle(2.5)
        capture("Presenter")
        XCTAssertNotEqual(element("slidePosition").label, oldPosition)
        XCTAssertTrue(notes.exists && slide.exists)
        if notes.exists && slide.exists {
            XCTAssertLessThan(notes.frame.midX, slide.frame.midX)
            XCTAssertGreaterThan(notes.frame.width, 360)
            XCTAssertGreaterThan(slide.frame.width, 360)
            XCTAssertGreaterThan(button("Pause timer").frame.midY, slide.frame.maxY)
        }
        button("Pause timer").tap()
        button("Reset timer").tap()
        button("Swap panes").tap()
        settle()
        capture("Swapped")
        if notes.exists && slide.exists { XCTAssertGreaterThan(notes.frame.midX, slide.frame.midX) }
        button("Exit presentation").tap()
        settle()
        button("toggleFocus").tap()
        settle()
        XCTAssertTrue(button("toggleEditor").exists)
        hinge.angle = 0
        settle(2)
        capture("Folded")
        XCTAssertLessThan(app.frame.width, 600)
        hinge.angle = .pi
        settle(2)
        XCTAssertGreaterThan(app.frame.width, 800)
        XCTAssertTrue(button("toggleEditor").exists)
        capture("Reopened")
    }
}
