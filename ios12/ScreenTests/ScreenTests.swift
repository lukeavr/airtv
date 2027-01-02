import XCTest

/// Uses the app as a person would, with stand-ins for TorBox, The Movie Database (`Checks/standins.mjs`) and the TV (`ios/Fixtures/tv.mjs`).
final class ScreenTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment = ["AIRTV_TORBOX": "http://localhost:9300", "AIRTV_TMDB": "http://localhost:9302", "AIRTV_IMPORT": ProcessInfo.processInfo.environment["SETTINGS"] ?? ""]
    }

    // XCTest runs these in the order of their names. The first one leaves its settings for the others.

    override func tearDown() {
        if testRun?.hasSucceeded == false { take("91-failed-" + name.filter(\.isNumber)) }
    }

    func test1Everything() {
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

        if ProcessInfo.processInfo.environment["NO_VIDEO"] == nil { watch() }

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
        // The browser that stands in for the TV can take too long to open the first time.
        var asksForCode = false
        for _ in 1...3 where !asksForCode {
            app.staticTexts["Enter an address"].tap()
            app.alerts.textFields.firstMatch.typeText("localhost")
            app.alerts.buttons["Connect"].tap()
            asksForCode = app.alerts["Code on the TV"].waitForExistence(timeout: 30)
        }
        take("8-code")
        XCTAssert(asksForCode)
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

    /// Quick taps on the skip buttons have to end at the right place, with the video still playing.
    func test2QuickSkips() {
        start()
        play(3)
        for round in 1...3 {
            let from = place()
            press("+10 s", 8)
            sleep(5)
            let there = place()
            XCTAssert((there - from) >= 78 && (there - from) <= 125, "Round \(round) went from \(from) to \(there)")
            press("−10 s", 8)
            sleep(5)
            XCTAssert(place() < there - 50, "Round \(round) did not go back from \(there)")
            assertMoving()
        }
        take("20-after-skips")
        close()
    }

    /// Leaving the app lets go of the video. Play opens it again at the same place.
    func test3LeavingAndComingBack() {
        start()
        play(4)
        press("+10 s")
        sleep(4)
        for round in 1...4 {
            let from = place()
            // Every second time it is paused first.
            if round % 2 == 0 { press("Pause") }
            XCUIDevice.shared.press(.home)
            sleep(round == 4 ? 40 : 6)
            app.activate()
            comeBack(from: from, round: "Round \(round)")
        }
        take("21-after-leaving")
        // It can also be closed while it rests.
        XCUIDevice.shared.press(.home)
        sleep(4)
        app.activate()
        close()
    }

    /// The same, with the button that puts the iPad to sleep.
    func test4SleepAndWake() throws {
        let press = NSSelectorFromString("pressLockButton")
        guard XCUIDevice.shared.responds(to: press) else { return XCTFail("This Xcode cannot press the lock button") }
        start()
        play(5)
        for round in 1...3 {
            let from = place()
            XCUIDevice.shared.perform(press)
            sleep(round == 3 ? 40 : 8)
            take("22-asleep-\(round)")
            XCUIDevice.shared.perform(press)
            sleep(2)
            XCUIDevice.shared.press(.home)
            sleep(2)
            app.activate()
            comeBack(from: from, round: "Sleep \(round)")
        }
        take("22-after-sleep")
        close()
    }

    /// `screens.sh` compares the memory after each of these.
    func test5ManyVideos() {
        start()
        for round in 1...12 {
            play(6)
            if round % 3 == 0 { press("+10 s", 2) }
            if round % 4 != 0 { sleep(2) }
            close()
        }
        // The app still answers at once.
        tab("Explore")
        XCTAssert(app.staticTexts["Far Orchard"].firstMatch.waitForExistence(timeout: 20))
    }

    /// One tap has to be enough to show or hide the buttons.
    func test6FirstTap() {
        start()
        play(1)
        for round in 1...10 {
            let wasShown = app.buttons["Subtitles"].exists
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
            usleep(400_000)
            XCTAssertNotEqual(app.buttons["Subtitles"].exists, wasShown, "Tap \(round) did nothing")
        }
        close()
    }

    /// A 4K HEVC video warns first, and can still be played here.
    func test7TooMuchForThisiPad() {
        start()
        tab("Library")
        app.collectionViews.staticTexts["Paper Lanterns"].firstMatch.tap()
        let button = app.buttons.matching(NSPredicate(format: "(label BEGINSWITH 'Play' OR label BEGINSWITH 'Resume') AND NOT label CONTAINS ' on '")).firstMatch
        XCTAssert(button.waitForExistence(timeout: 10))
        button.tap()
        let here = app.buttons["Play here anyway"]
        let found = here.waitForExistence(timeout: 20)
        take("23-warning")
        XCTAssert(found)
        here.tap()
        XCTAssert(app.buttons["Pause"].waitForExistence(timeout: 20))
        sleep(3)
        close()
    }

    /// A movie and a season that TorBox does not have, or not in full, can be marked as watched.
    func test8Marks() {
        start()
        tab("Explore")
        let movie = app.staticTexts["Far Orchard"].firstMatch
        XCTAssert(movie.waitForExistence(timeout: 20))
        sleep(2)
        movie.press(forDuration: 1.2)
        XCTAssert(app.buttons["Mark as watched"].waitForExistence(timeout: 5))
        take("24-poster-menu")
        app.buttons["Mark as watched"].tap()
        sleep(1)
        take("24-poster-marked")
        app.staticTexts["Far Orchard"].firstMatch.press(forDuration: 1.2)
        XCTAssert(app.buttons["Mark as unwatched"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Mark as watched"].exists)
        app.buttons["Mark as unwatched"].tap()
        sleep(1)

        tab("Library")
        openShow()
        app.buttons["Season 1  ▾"].tap()
        app.buttons["Season 2"].firstMatch.tap()
        sleep(2)
        app.buttons["More"].firstMatch.tap()
        XCTAssert(app.buttons["Mark season 2 as watched"].waitForExistence(timeout: 5))
        take("25-season-menu")
        app.buttons["Mark season 2 as watched"].tap()
        // The sixth has no file. Its mark shows that the list of episodes was used.
        let last = app.staticTexts["✓ 6. The tide 6"].firstMatch
        for _ in 1...4 where !last.waitForExistence(timeout: 2) { app.swipeUp() }
        take("25-season-marked")
        XCTAssert(last.exists)
        // All of it that is in TorBox can still be played.
        for _ in 1...4 { app.swipeDown() }
        take("25-after-marking")
        XCTAssert(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Play S' OR label BEGINSWITH 'Resume S'")).firstMatch.exists)
    }

    // MARK: Helpers

    /// Plays an episode, skips, looks at the subtitles and closes it.
    private func watch() {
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
    }

    /// Opens the app, and brings the settings in when an earlier test did not.
    private func start() {
        app.launchEnvironment["AIRTV_IMPORT"] = ""
        app.launch()
        if app.collectionViews.staticTexts["Tide Pools"].firstMatch.waitForExistence(timeout: 15) { return }
        app.launchEnvironment["AIRTV_IMPORT"] = ProcessInfo.processInfo.environment["SETTINGS"] ?? ""
        app.launch()
        XCTAssert(app.navigationBars["Import"].waitForExistence(timeout: 20))
        app.navigationBars["Import"].buttons["Import"].tap()
        XCTAssert(app.alerts["Imported"].waitForExistence(timeout: 20))
        app.alerts.buttons["OK"].tap()
        XCTAssert(app.collectionViews.staticTexts["Tide Pools"].firstMatch.waitForExistence(timeout: 20))
    }

    /// The library moves while its parts come in, and a tap can then open something else.
    private func openShow() {
        let seasons = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Season 1'")).firstMatch
        for _ in 1...3 {
            sleep(2)
            app.collectionViews.staticTexts["Tide Pools"].firstMatch.tap()
            if seasons.waitForExistence(timeout: 5) { return }
            app.navigationBars.buttons["Library"].firstMatch.tap()
        }
        XCTFail("The page of the show did not open")
    }

    /// Plays an episode from its show's page, which it opens when needed.
    private func play(_ number: Int) {
        let episode = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH '\(number). The tide \(number)'")).firstMatch
        if !episode.exists {
            openShow()
            sleep(2)
            for _ in 1...4 where !episode.waitForExistence(timeout: 2) { app.swipeUp() }
            XCTAssert(episode.exists)
        }
        episode.tap()
        // The button says so from the start. The place only moves when there is a picture.
        XCTAssert(app.buttons["Pause"].waitForExistence(timeout: 20))
        assertMoving()
    }

    private func close() {
        press("Close")
        XCTAssert(app.buttons["Close"].waitForNonExistence(timeout: 5), "The player did not close")
    }

    /// Shows the player's buttons, which hide after a while.
    private func bars() {
        // They can hide between a look and a tap, and that tap then does the opposite.
        for _ in 1...3 {
            if app.buttons["Subtitles"].exists { return }
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
            if app.buttons["Subtitles"].waitForExistence(timeout: 2) { return }
        }
        XCTFail("The buttons did not show")
    }

    /// Taps a button of the player, as quickly after each other as a person can. The buttons are shown afresh first, so that they do not hide just then.
    private func press(_ name: String, _ times: Int = 1) {
        if app.buttons["Subtitles"].exists {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
            usleep(300_000)
        }
        bars()
        if times > 1 { app.buttons[name].tap(withNumberOfTaps: times, numberOfTouches: 1) } else { app.buttons[name].tap() }
    }

    /// The place in the video, in seconds.
    private func place() -> Int {
        for _ in 1...5 {
            bars()
            // The buttons can hide between the two.
            guard let text = try? app.staticTexts["place"].snapshot().label else { continue }
            return text.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        }
        XCTFail("The place in the video does not show")
        return 0
    }

    private func assertMoving() {
        let from = place()
        for _ in 1...20 {
            sleep(1)
            if place() > from { return }
        }
        take("90-stuck")
        XCTFail("The video does not play on from \(from)")
    }

    /// After the app was left or the iPad slept, nothing plays until it is asked to, and then from the same place.
    private func comeBack(from: Int, round: String) {
        XCTAssert(app.buttons["Play"].waitForExistence(timeout: 10), "\(round): no Play button")
        XCTAssert(abs(place() - from) <= 8, "\(round): was at \(from), and is now at \(place())")
        press("Play")
        XCTAssert(app.buttons["Pause"].waitForExistence(timeout: 20), "\(round): it did not open again")
        assertMoving()
        XCTAssert(abs(place() - from) <= 25, "\(round): was at \(from), and plays at \(place())")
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
