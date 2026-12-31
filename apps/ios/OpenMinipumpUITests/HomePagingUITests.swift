// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

/// The home screen has two pages ("Jetzt", "Ausblick"). Swiping sideways switches them,
/// except on the chart, where a sideways drag moves the selection instead.
final class HomePagingUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demoData"]
        app.launch()
    }

    private var outlookVisible: Bool { app.staticTexts["Vorrat"].isHittable }

    func testSwipeSwitchesPagesBothWays() {
        let value = app.buttons["Jetzt"]
        XCTAssertTrue(value.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Vorrat"].exists && outlookVisible)
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["Vorrat"].waitForExistence(timeout: 3))
        XCTAssertTrue(outlookVisible, "swipe left must open the outlook page")
        app.swipeRight()
        XCTAssertTrue(app.otherElements["glucoseChart"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.otherElements["glucoseChart"].isHittable, "swipe right must return to the first page")
    }

    func testSwipeOnChartDoesNotSwitchPage() {
        let chart = app.otherElements["glucoseChart"]
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        chart.swipeLeft()
        XCTAssertTrue(chart.isHittable, "a sideways drag on the chart scrubs, the page stays")
        // Paging must still work afterwards (the chart lock must not stick).
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["Vorrat"].waitForExistence(timeout: 3))
        XCTAssertTrue(outlookVisible, "paging must work again after scrubbing the chart")
    }

    func testSwitcherTap() {
        XCTAssertTrue(app.buttons["Ausblick"].waitForExistence(timeout: 10))
        app.buttons["Ausblick"].tap()
        XCTAssertTrue(app.staticTexts["Vorrat"].waitForExistence(timeout: 3))
        app.buttons["Jetzt"].tap()
        XCTAssertTrue(app.otherElements["glucoseChart"].waitForExistence(timeout: 3))
    }

    func testPreviewOpensOutlook() {
        let preview = app.buttons["outlookPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        if !preview.isHittable { app.swipeUp() }
        preview.tap()
        XCTAssertTrue(app.staticTexts["Vorrat"].waitForExistence(timeout: 3))
        XCTAssertTrue(outlookVisible, "tapping the preview must open the outlook page")
    }
}

/// Settings: short list, one page per topic; the design can be switched without leaving the page.
final class SettingsUITests: XCTestCase {
    func testSwitchingTheDesignKeepsThePageOpen() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoData"]
        app.launch()
        XCTAssertTrue(app.buttons["Einstellungen"].waitForExistence(timeout: 10))
        app.buttons["Einstellungen"].tap()
        app.staticTexts["Aussehen"].tap()
        for design in ["terminal", "retro", "neon", "paper", "standard"] {
            let button = app.buttons["design.\(design)"]
            XCTAssertTrue(button.waitForExistence(timeout: 5), design)
            button.tap()
            XCTAssertTrue(button.isSelected, design)
        }
        XCTAssertTrue(app.navigationBars["Aussehen"].exists)
    }

    func testEverySettingsPageOpens() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoData"]
        app.launch()
        XCTAssertTrue(app.buttons["Einstellungen"].waitForExistence(timeout: 10))
        app.buttons["Einstellungen"].tap()
        for title in ["Pumpe & Sensor", "Funktionen", "Alarme", "Erinnerungen", "Aussehen", "Widgets & Live-Aktivität",
                      "Nightscout", "Apple Health", "Lokale API & Pebble", "Anleitung", "Info"] {
            let row = app.staticTexts[title].firstMatch
            _ = row.waitForExistence(timeout: 2)
            if !row.exists || !row.isHittable { app.swipeUp() }
            XCTAssertTrue(row.waitForExistence(timeout: 3), title)
            row.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 3), title)
            app.navigationBars[title].buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Einstellungen"].waitForExistence(timeout: 3), title)
        }
    }
}

/// The two estimates only turn on after their warning was confirmed.
final class EstimateWarningUITests: XCTestCase {
    func testForecastNeedsConfirmation() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoData", "-screen", "features", "-feature.forecast", "NO"]
        app.launch()
        let toggle = app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "30-Minuten-Prognose")).firstMatch
        XCTAssertTrue(app.navigationBars["Funktionen"].waitForExistence(timeout: 10))
        for _ in 0..<6 where !(toggle.exists && toggle.isHittable) { app.swipeUp() }
        XCTAssertTrue(toggle.isHittable)
        toggle.switches.firstMatch.tap()
        XCTAssertTrue(app.alerts["Prognose einschalten?"].waitForExistence(timeout: 3))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
        app.alerts.buttons["Abbrechen"].tap()
        XCTAssertEqual(toggle.value as? String, "0", "cancelling must leave it off")
    }
}
