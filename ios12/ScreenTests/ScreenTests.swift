import XCTest

/// Uses the app as a person would, with stand-ins for TorBox, The Movie Database (`Checks/standins.mjs`) and the TV (`ios/Fixtures/tv.mjs`).
final class ScreenTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment = ["AIRTV_TORBOX": "http://localhost:9300", "AIRTV_TMDB": "http://localhost:9302", "AIRTV_IMPORT": ProcessInfo.processInfo.environment["SETTINGS"] ?? ""]
    }

    func testEverything() {
        app.launch()
        // A file with settings comes in, as if by AirDrop.
        XCTAssert(app.navigationBars["Import"].waitForExistence(timeout: 20))
        take("1-import")
        app.navigationBars["Import"].buttons["Import"].tap()
        XCTAssert(app.alerts["Imported"].waitForExistence(timeout: 20))
        app.alerts.buttons["OK"].tap()
        app.launchEnvironment["AIRTV_IMPORT"] = ""

        let show = app.collectionViews.staticTexts["Tide Pools"].firstMatch
        XCTAssert(show.waitForExistence(timeout: 30))
        sleep(4)
        take("2-library")
        show.tap()
        // The first one has a mark in front, because it has been watched.
        let second = app.staticTexts["2. The tide 2"].firstMatch.waitForExistence(timeout: 10)
        sleep(1)
        take("3-show")
        XCTAssert(second)

        app.staticTexts["2. The tide 2"].firstMatch.tap()
        XCTAssert(app.buttons["Pause"].waitForExistence(timeout: 20))
        sleep(6)
        take("4-player")
        if !app.buttons["Subtitles"].exists { app.windows.firstMatch.tap() }
        app.buttons["+10 s"].tap()
        sleep(3)
        if !app.buttons["Subtitles"].exists { app.windows.firstMatch.tap() }
        app.buttons["Subtitles"].tap()
        sleep(1)
        take("5-subtitles")
        app.buttons.matching(NSPredicate(format: "label ENDSWITH 'Off'")).firstMatch.tap()
        if !app.buttons["Close"].waitForExistence(timeout: 2) { app.windows.firstMatch.tap() }
        app.buttons["Close"].tap()
        sleep(2)
        take("6-after-playing")

        tab("Explore")
        XCTAssert(app.staticTexts["Far Orchard"].firstMatch.waitForExistence(timeout: 20))
        sleep(2)
        take("6-explore")
        app.staticTexts["Far Orchard"].firstMatch.tap()
        sleep(3)
        take("6-title-elsewhere")

        // The TV.
        tab("Settings")
        sleep(1)
        take("7-settings")
        app.staticTexts["Add a TV"].tap()
        app.staticTexts["Enter an address"].tap()
        app.alerts.textFields.firstMatch.typeText("localhost")
        app.alerts.buttons["Connect"].tap()
        XCTAssert(app.alerts["Code on the TV"].waitForExistence(timeout: 60))
        app.alerts.textFields.firstMatch.typeText(code())
        app.alerts.buttons["Pair"].tap()
        XCTAssert(app.staticTexts["Forget this TV"].waitForExistence(timeout: 20))
        take("8-tv")
        tab("Library")
        sleep(1)
        XCTAssert(app.buttons["Play on TV"].waitForExistence(timeout: 5))
        app.buttons["Play on TV"].tap()
        XCTAssert(app.buttons["Play here"].waitForExistence(timeout: 60))
        sleep(4)
        take("9-remote")
        app.buttons["Done"].tap()
        sleep(1)
        take("10-tv-bar")
    }

    /// The tabs are at the top on an iPad with iOS 18, and count as ordinary buttons there.
    private func tab(_ name: String) {
        let usual = app.tabBars.buttons[name]
        (usual.exists ? usual : app.buttons[name].firstMatch).tap()
    }

    private func code() -> String {
        (try? String(contentsOf: URL(string: "http://localhost:9301/code")!, encoding: .utf8)) ?? ""
    }

    private func take(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PICTURES"] else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
    }
}
