import XCTest
import UIKit

final class DuoTests: XCTestCase {
    @MainActor
    private func launchDeck(halfSize: Bool = false) throws -> XCUIApplication {
        let app = XCUIApplication()
        let fixture = try XCTUnwrap(Bundle(for: DuoTests.self).url(forResource: "Spread", withExtension: "tex"))
        let source = try String(contentsOf: fixture, encoding: .utf8)
        // At half size each pane is 227 PDF points wide, so even a folded
        // simulator has to enlarge the PDF to fill the available space.
        app.launchEnvironment["DUOTEX_TEST_SOURCE"] = (halfSize ? "\\mag=500\n" : "") + source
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

    // Spread.tex has a pale teal background right across the notes half.
    // Sample inside the far edge of the fitted paper, beyond the old
    // native-width rendering. A frame-size assertion alone misses blank PDF space.
    @MainActor
    private func checkNotesFit(_ notes: XCUIElement) throws {
        let image = try XCTUnwrap(notes.screenshot().image.cgImage)
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let fittedWidth = min(w, h * 16 / 9)
        let sample = CGRect(x: w / 2 + 0.39 * fittedWidth, y: h / 2, width: 6, height: 6)
        let patch = try XCTUnwrap(image.cropping(to: sample))
        let rgb = CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: rgb,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(patch, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixel = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        XCTAssertGreaterThan(Int(pixel[0]), 190)
        XCTAssertGreaterThan(Int(pixel[1]) - Int(pixel[0]), 6, "Notes should reach the far edge")
    }

    @MainActor
    private func checkEditorLayouts(_ app: XCUIApplication) {
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        func choose(_ name: String) {
            element("workspaceLayout").tap()
            let option = app.buttons[name].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
        }
        let grip = element("workspaceDivider")
        let editor = element("sourceEditor")
        let editorToggle = app.buttons["toggleEditor"].firstMatch
        choose("Stacked")
        XCTAssertTrue(grip.waitForExistence(timeout: 5))
        XCTAssertLessThan(editor.frame.midY, grip.frame.midY)
        XCTAssertLessThan(grip.frame.midY, editorToggle.frame.midY)
        let start = grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let originalY = grip.frame.midY
        start.press(forDuration: 0.15, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 50)))
        XCTAssertGreaterThan(grip.frame.midY, originalY + 20)
        capture("StackedEditor", app: app)
        grip.doubleTap()
        XCTAssertEqual(grip.frame.midY, originalY, accuracy: 3)
        editorToggle.tap()
        XCTAssertFalse(grip.exists && grip.isHittable)
        editorToggle.tap()
        app.buttons["toggleFocus"].firstMatch.tap()
        choose("Side by Side")
        XCTAssertLessThan(editor.frame.midX, grip.frame.midX)
        XCTAssertFalse(editorToggle.exists)
        XCTAssertGreaterThan(grip.frame.height, grip.frame.width)
        capture("SideBySideFocus", app: app)
        app.buttons["toggleFocus"].firstMatch.tap()
        // The PDF toolbar is only present outside Focus Mode.
        XCTAssertTrue(editorToggle.waitForExistence(timeout: 5))
        XCTAssertLessThan(grip.frame.midX, editorToggle.frame.midX)
        choose("Automatic")
    }

    // This test also runs on Duo runtimes that cannot automate hinge changes.
    @MainActor
    func testPresenterGestures() throws {
        let app = try launchDeck(halfSize: true)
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
        checkEditorLayouts(app)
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
        let horizontal = frame.width >= 560 || frame.width > frame.height
        func extent(_ rect: CGRect) -> CGFloat { horizontal ? rect.width : rect.height }
        if horizontal { XCTAssertLessThan(notes.frame.midX, slide.frame.midX) }
        else { XCTAssertLessThan(notes.frame.midY, slide.frame.midY) }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func drag(to fraction: CGFloat) {
            let across = divider.frame.height > divider.frame.width
            let x = across ? frame.minX + frame.width * fraction : frame.midX
            let y = across ? frame.midY : frame.minY + frame.height * fraction
            let target = origin.withOffset(CGVector(dx: x - app.frame.minX, dy: y - app.frame.minY))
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
        XCTAssertEqual(extent(notes.frame) / extent(frame), 0.32, accuracy: 0.04)
        capture("Resized", app: app)
        drag(to: 0.05)
        XCTAssertFalse(notes.exists && notes.isHittable)
        XCTAssertEqual(extent(slide.frame), extent(frame), accuracy: 2)
        XCTAssertTrue(app.buttons["Pause timer"].isHittable)
        capture("SlideOnly", app: app)
        slide.swipeLeft()
        XCTAssertNotEqual(position.label, first)
        drag(to: 0.65)
        XCTAssertEqual(extent(notes.frame) / extent(frame), 0.65, accuracy: 0.04)
        drag(to: 0.81)
        capture("WideNotes", app: app)
        try checkNotesFit(notes)
        drag(to: 0.95)
        XCTAssertFalse(slide.exists && slide.isHittable)
        XCTAssertEqual(extent(notes.frame), extent(frame), accuracy: 2)
        capture("NotesOnly", app: app)
        try checkNotesFit(notes)
        notes.swipeRight()
        XCTAssertEqual(position.label, first)
        divider.doubleTap()
        XCTAssertEqual(extent(notes.frame), extent(slide.frame), accuracy: 2)
        capture("EqualPanes", app: app)

        let rewind = app.buttons["First slide"].firstMatch
        XCTAssertFalse(rewind.isEnabled)
        app.buttons["Next slide"].tap()
        app.buttons["Next slide"].tap()
        XCTAssertEqual(position.label, "3/3")
        rewind.tap()
        XCTAssertEqual(position.label, "1/3")
        XCTAssertTrue(app.buttons["Pause timer"].isHittable)
        XCTAssertFalse(rewind.isEnabled)

        func selectLayout(_ choice: String) {
            element("presentationLayout").tap()
            let option = app.buttons[choice].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
        }

        // Force both directions on the same screen, without rotating the simulator.
        selectLayout("Side by Side")
        XCTAssertLessThan(notes.frame.midX, slide.frame.midX)
        XCTAssertEqual(notes.frame.height, frame.height, accuracy: 2)
        drag(to: 0.38)
        XCTAssertEqual(notes.frame.width / frame.width, 0.38, accuracy: 0.04)
        capture("SideBySide", app: app)

        selectLayout("Stacked")
        XCTAssertLessThan(notes.frame.midY, slide.frame.midY)
        XCTAssertEqual(notes.frame.width, frame.width, accuracy: 2)
        XCTAssertEqual(notes.frame.height / frame.height, 0.38, accuracy: 0.04)
        drag(to: 0.62)
        XCTAssertEqual(notes.frame.height / frame.height, 0.62, accuracy: 0.04)
        capture("Stacked", app: app)
        drag(to: 0.05)
        XCTAssertEqual(slide.frame.height, frame.height, accuracy: 2)
        drag(to: 0.35)
        XCTAssertEqual(notes.frame.height / frame.height, 0.35, accuracy: 0.04)
        drag(to: 0.95)
        XCTAssertEqual(notes.frame.height, frame.height, accuracy: 2)
        divider.doubleTap()
        XCTAssertEqual(notes.frame.height, slide.frame.height, accuracy: 2)
        XCTAssertEqual(position.label, first)
        XCTAssertTrue(app.buttons["Pause timer"].isHittable)
        selectLayout("Automatic")
        XCTAssertEqual(extent(notes.frame), extent(frame) / 2, accuracy: 2)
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
