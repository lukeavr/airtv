import XCTest

/// Uses the app as a person would, with a stand-in for TorBox (`Fixtures/torbox.mjs`).
final class AppTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["AIRTV_TORBOX"] = "http://localhost:9300"
        app.launchEnvironment["AIRTV_CONTROLS"] = "12"
    }

    func testLibraryAndPlayer() throws {
        app.launchArguments = ["-reset"]
        app.launch()
        enterKey("wrong")
        XCTAssert(app.staticTexts["keyProblem"].waitForExistence(timeout: 10))
        takePicture("welcome")
        enterKey("sample-box-pass")
        XCTAssert(item("Drakensberg holiday").waitForExistence(timeout: 15))
        XCTAssert(item("Grans 80th birthday").exists, "A single video appears by itself")
        open("Drakensberg holiday", "Part 1")
        waitForPosition(past: 2)
        takePicture("player")

        // Subtitles, from the file and from the menu.
        app.buttons["Subtitles"].firstMatch.tap()
        let off = app.buttons["Off"].firstMatch
        XCTAssert(off.waitForExistence(timeout: 5))
        takePicture("subtitles")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'SRT'")).firstMatch.tap()

        // Skips, and resumes from there after closing.
        // Two quick taps on the right skip 10 seconds, and a two-finger tap pauses.
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.4))
        right.doubleTap()
        takePicture("ripple")
        app.windows.firstMatch.twoFingerTap()
        XCTAssert(app.buttons["Play"].waitForExistence(timeout: 3))
        app.windows.firstMatch.twoFingerTap()
        XCTAssert(app.buttons["Pause"].waitForExistence(timeout: 3))
        for _ in 0..<8 { press("Forward 10 seconds") }
        waitForPosition(past: 80)
        takePicture("player-subtitles")
        press("close")
        XCTAssert(item("Part 1").waitForExistence(timeout: 5))
        takePicture("folder")

        // The library and the position are still there after a restart.
        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssert(app.staticTexts["Continue Watching"].firstMatch.waitForExistence(timeout: 10))
        sleep(2)
        takePicture("library")
        item("Part 1").tap()
        waitForPosition(past: 80)
        press("close")
    }

    /// Leaves the app during a video. Whether a small window opens depends on the simulator, so its events are read in the log.
    func testLeavingTheApp() throws {
        app.launchArguments = ["-reset"]
        app.launch()
        enterKey("sample-box-pass")
        open("Drakensberg holiday", "Part 1")
        waitForPosition(past: 3)
        XCUIDevice.shared.press(.home)
        sleep(5)
        takePicture("small-window")
        app.activate()
        sleep(2)
        takePicture("returned")
        if app.buttons["Play"].exists { press("Play") }
        waitForPosition(past: 8)
        if app.buttons["Picture in picture"].exists {
            press("Picture in picture")
            sleep(4)
            takePicture("small-window-by-hand")
        }
    }

    /// Pairs with the simulated TV (`Fixtures/tv.mjs`), hands a video over, uses the remote and brings the video back.
    func testTV() throws {
        app.launchArguments = ["-reset"]
        app.launch()
        enterKey("sample-box-pass")
        open("Drakensberg holiday", "Part 1")
        waitForPosition(past: 3)
        press("Play on TV")
        takePicture("play-on")
        app.buttons["Add a TV"].firstMatch.tap()
        let address = app.textFields["Such as 192.0.2.10"]
        XCTAssert(address.waitForExistence(timeout: 5))
        address.tap()
        address.typeText("127.0.0.1")
        app.buttons["Connect"].firstMatch.tap()
        let code = app.textFields["Six digits"]
        XCTAssert(code.waitForExistence(timeout: 20))
        takePicture("tv-code")
        code.tap()
        code.typeText(try askTV("code"))

        // The video that was playing moves over by itself.
        let position = app.staticTexts["tvPosition"]
        XCTAssert(position.waitForExistence(timeout: 40))
        XCTAssertEqual(try askTV("status"), "playing")
        sleep(1)
        takePicture("remote")
        app.buttons["Pause"].firstMatch.tap()
        XCTAssert(app.buttons["Play"].firstMatch.waitForExistence(timeout: 3))
        sleep(1)
        XCTAssertEqual(try askTV("status"), "paused")
        app.buttons["Play"].firstMatch.tap()

        // The TV keeps playing behind the library.
        app.buttons["Back to the library"].firstMatch.tap()
        let bar = app.buttons.matching(NSPredicate(format: "label CONTAINS 'On Living room TV'")).firstMatch
        XCTAssert(bar.waitForExistence(timeout: 5))
        takePicture("tv-bar")
        bar.tap()
        XCTAssert(position.waitForExistence(timeout: 5))

        app.buttons["Play here"].firstMatch.tap()
        waitForPosition(past: 5)
        sleep(2)
        XCTAssertEqual(try askTV("status"), "stopped")
        press("close")
    }

    /// Each title is level with the buttons at the top right, and the iPhone can search from every page except Settings.
    func testTitlesAndSearch() throws {
        app.launchArguments = ["-reset"]
        app.launch()
        enterKey("sample-box-pass")
        let isPhone = UIDevice.current.userInterfaceIdiom == .phone
        let search = isPhone ? app.buttons["Search"].firstMatch : app.searchFields.firstMatch
        for place in ["Library", "Continue Watching", "Recently added", "Folders"] {
            app.buttons[place].firstMatch.tap()
            let title = app.navigationBars.staticTexts[place].firstMatch
            XCTAssert(title.waitForExistence(timeout: 10), place)
            XCTAssert(search.waitForExistence(timeout: 5), "Search on \(place)")
            sleep(1)
            takePicture("title-\(place)")
            XCTAssertEqual(title.frame.midY, search.frame.midY, accuracy: 12, "\(place) is level with search")
        }
        let folder = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Drakensberg holiday'")).firstMatch
        XCTAssert(folder.waitForExistence(timeout: 15))
        folder.tap()
        XCTAssert(app.navigationBars["Drakensberg holiday"].waitForExistence(timeout: 5))
        sleep(1)
        takePicture("title-folder")
        if isPhone {
            search.tap()
            let field = app.textFields["Search your videos"]
            XCTAssert(field.waitForExistence(timeout: 5))
            field.typeText("wedd")
            XCTAssert(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Weddings'")).firstMatch.waitForExistence(timeout: 10), "A folder page searches the whole library")
            takePicture("search-folder")
            app.buttons["Close search"].firstMatch.tap()
            XCTAssert(field.waitForNonExistence(timeout: 5))
            XCTAssert(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Part 1'")).firstMatch.waitForExistence(timeout: 5))
        }
        app.buttons["Explore"].firstMatch.tap()
        XCTAssert(app.navigationBars.staticTexts["Explore"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Settings"].firstMatch.tap()
        XCTAssert(app.navigationBars.staticTexts["Settings"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(search.exists)
        sleep(1)
        takePicture("title-Settings")
    }

    private func askTV(_ what: String) throws -> String {
        try String(contentsOf: URL(string: "http://localhost:9301/\(what)")!, encoding: .utf8)
    }

    func testEndAndRefusedLink() throws {
        app.launchArguments = ["-reset"]
        app.launch()
        enterKey("sample-box-pass")

        // The first link to this one is refused, so it plays only if the app asks for another.
        open("Weddings", "Part 3")
        waitForPosition(past: 2)
        press("close")
        goBack()

        open("Drakensberg holiday", "Part 2")
        waitForPosition(past: 1)
        showControls()
        let bar = app.otherElements["Position"].firstMatch
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: bar.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)))
        let next = app.buttons["Play next"].firstMatch
        XCTAssert(next.waitForExistence(timeout: 25))
        takePicture("play-next")
        next.tap()
        XCTAssert(app.staticTexts["Part 3"].firstMatch.waitForExistence(timeout: 10))
        waitForPosition(past: 1)
        press("close")
        XCTAssert(item("Watched").waitForExistence(timeout: 5))
    }

    // MARK: Steps

    private func enterKey(_ key: String) {
        let field = app.secureTextFields["key"]
        XCTAssert(field.waitForExistence(timeout: 20))
        field.tap()
        if let old = field.value as? String, !old.isEmpty, old != "TorBox API key" {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20))
        }
        field.typeText(key + "\n")
    }

    private func open(_ folder: String, _ video: String) {
        XCTAssert(item(folder).waitForExistence(timeout: 15))
        item(folder).tap()
        XCTAssert(item(video).waitForExistence(timeout: 5))
        item(video).tap()
    }

    /// A card or row. Each is one button, and its label holds all of its texts.
    private func item(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func goBack() {
        let back = app.navigationBars.buttons["Library"].firstMatch
        XCTAssert(back.waitForExistence(timeout: 5))
        back.tap()
    }

    private func showControls() {
        if !app.buttons["close"].isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        }
        XCTAssert(app.buttons["close"].waitForExistence(timeout: 3))
    }

    private func press(_ name: String) {
        showControls()
        app.buttons[name].firstMatch.tap()
    }

    private func waitForPosition(past target: Int) {
        let end = Date.now.addingTimeInterval(40)
        while Date.now < end {
            // The controls can hide at any moment, so the clock is read in one go.
            if let label = try? app.staticTexts["position"].snapshot().label {
                let parts = label.split(separator: ":").compactMap { Int($0) }
                if parts.reduce(0, { $0 * 60 + $1 }) >= target { return }
            } else if !app.buttons["close"].exists {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
            }
            usleep(300_000)
        }
        XCTFail("The video did not get past \(target) seconds")
    }

    private func takePicture(_ name: String) {
        let start = ProcessInfo.processInfo.environment["PICTURES"] ?? "\(NSTemporaryDirectory())test"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(filePath: "\(start)-\(name).png"))
    }
}
