import XCTest

final class DuoTests: XCTestCase {
    @MainActor
    private func launchDeck() throws -> XCUIApplication {
        let app = XCUIApplication()
        let fixture = try XCTUnwrap(Bundle(for: DuoTests.self).url(forResource: "Spread", withExtension: "tex"))
        app.launchEnvironment["DUOTEX_TEST_SOURCE"] = try String(contentsOf: fixture, encoding: .utf8)
        app.launch()

        return app
    }

    @MainActor
    private func capture(_ name: String, app: XCUIApplication) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        print("CAPTURE \(name) • \(app.frame) • \(screenshot.image.size)")
    }

    // This test also runs on Duo runtimes that cannot automate hinge changes.
    @MainActor
    func testPresenterGestures() throws {
        let app = try launchDeck()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        let compile = app.buttons["Compile"].firstMatch
        XCTAssertTrue(compile.waitForExistence(timeout: 10))
        compile.tap()
        let show = app.buttons["presentDeck"].firstMatch
        guard show.waitForExistence(timeout: 85) else {
            capture("CompileFailed", app: app)
            XCTFail("Missing spread")
            return
        }
        show.tap()
        let divider = element("presentationDivider")
        guard divider.waitForExistence(timeout: 10) else {
            capture("MissingDivider", app: app)
            XCTFail("Missing divider")
            return
        }
        let notes = element("speakerNotes"), slide = element("currentSlide")
        let position = element("slidePosition")
        let frame = notes.frame.union(slide.frame)
        XCTAssertLessThan(notes.frame.midX, slide.frame.midX)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func drag(to fraction: CGFloat) {
            let target = origin.withOffset(CGVector(dx: frame.minX - app.frame.minX + frame.width * fraction,
                                                    dy: frame.midY - app.frame.minY))
            divider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.15, thenDragTo: target)
        }
        let first = position.label
        notes.swipeLeft()
        XCTAssertNotEqual(position.label, first)
        slide.swipeRight()
        XCTAssertEqual(position.label, first)
        for pane in [notes, slide] {
            pane.pinch(withScale: 2.2, velocity: 2)
            let zoom = try XCTUnwrap(pane.value as? String)
            XCTAssertNotEqual(zoom, "100%")
            XCTAssertEqual((pane === notes ? slide : notes).value as? String, "100%")
            pane.swipeLeft()
            XCTAssertEqual(position.label, first)
            pane.doubleTap()
            XCTAssertEqual(position.label, first)
        }
        drag(to: 0.32)
        XCTAssertEqual(notes.frame.width / frame.width, 0.32, accuracy: 0.04)
        capture("Resized", app: app)
        drag(to: 0.05)
        XCTAssertFalse(notes.exists && notes.isHittable)
        XCTAssertEqual(slide.frame.width, frame.width, accuracy: 2)
        XCTAssertTrue(app.buttons["Pause timer"].isHittable)
        capture("SlideOnly", app: app)
        slide.swipeLeft()
        XCTAssertNotEqual(position.label, first)
        drag(to: 0.65)
        XCTAssertEqual(notes.frame.width / frame.width, 0.65, accuracy: 0.04)
        drag(to: 0.95)
        XCTAssertFalse(slide.exists && slide.isHittable)
        XCTAssertEqual(notes.frame.width, frame.width, accuracy: 2)
        capture("NotesOnly", app: app)
        notes.swipeRight()
        XCTAssertEqual(position.label, first)
        divider.doubleTap()
        XCTAssertEqual(notes.frame.width, slide.frame.width, accuracy: 2)
        capture("EqualPanes", app: app)
    }

    @MainActor
    func testUnfoldedWorkspaceAndPresentation() throws {
        let app = try launchDeck()
        func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        func settle(_ seconds: TimeInterval = 1) { Thread.sleep(forTimeInterval: seconds) }
        defer { if testRun?.failureCount ?? 0 > 0 { print(app.debugDescription) } }
        let hinge = try XCTUnwrap(XCUIDevice.shared.hinge)
        // A simulator can already be unfolded at launch. Avoid asking an
        // older runtime to set a hinge angle unless a transition is needed.
        if app.frame.width < 600 { hinge.angle = .pi; settle(2) }
        XCTAssertGreaterThanOrEqual(min(app.frame.width, app.frame.height), 600)
        if app.frame.width < app.frame.height {
            XCUIDevice.shared.orientation = .landscapeLeft
            settle(2)
        }
        capture("Open", app: app)
        XCTAssertGreaterThan(app.frame.width, 800)
        XCTAssertTrue(button("toggleEditor").waitForExistence(timeout: 10))
        XCTAssertTrue(button("Compile").waitForExistence(timeout: 5))
        button("Compile").tap()
        let show = button("presentDeck")
        guard show.waitForExistence(timeout: 85) else {
            if button("Build log").exists { button("Build log").tap(); settle() }
            capture("Diagnostics", app: app)
            XCTFail("The compiler did not produce a spread.")
            return
        }
        settle()
        capture("Workspace", app: app)
        let editor = element("sourceEditor")
        XCTAssertTrue(editor.exists)
        let originalHeight = editor.frame.height
        button("toggleFocus").tap()
        settle()
        capture("Focus", app: app)
        XCTAssertFalse(button("toggleEditor").exists)
        XCTAssertFalse(element("buildStatus").exists)
        XCTAssertFalse(element("projectMenu").exists)
        XCTAssertGreaterThan(editor.frame.height, originalHeight + 60)
        XCTAssertLessThan(editor.frame.midX, app.frame.midX)
        XCTAssertGreaterThan(show.frame.midX, app.frame.midX)
        show.tap()
        settle(1.5)
        capture("PresenterStart", app: app)
        let next = button("Next slide")
        guard next.waitForExistence(timeout: 8) else { XCTFail("Missing advance button"); return }
        let notes = element("speakerNotes"), slide = element("currentSlide")
        let oldPosition = element("slidePosition").label
        if next.isEnabled { next.tap() } else { button("Previous slide").tap(); button("Start timer").tap() }
        settle(2.5)
        capture("Presenter", app: app)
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
        capture("Swapped", app: app)
        if notes.exists && slide.exists { XCTAssertGreaterThan(notes.frame.midX, slide.frame.midX) }
        button("Exit presentation").tap()
        settle()
        button("toggleFocus").tap()
        settle()
        XCTAssertTrue(button("toggleEditor").exists)
        XCUIDevice.shared.orientation = .portrait
        settle()
        hinge.angle = 0
        settle(2)
        capture("Folded", app: app)
        XCTAssertLessThan(app.frame.width, 600)
        hinge.angle = .pi
        settle(2)
        XCTAssertGreaterThanOrEqual(min(app.frame.width, app.frame.height), 600)
        XCUIDevice.shared.orientation = .landscapeLeft
        settle()
        XCTAssertGreaterThan(app.frame.width, 800)
        XCTAssertTrue(button("toggleEditor").exists)
        capture("Reopened", app: app)
    }
}
