import XCTest

final class OPPPrototypeUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testRealCatalogAttributionAndIdleMeasurement() throws {
        let app = XCUIApplication()
        app.launch()
        let average = app.staticTexts["averageSpeed"]
        XCTAssertTrue(average.waitForExistence(timeout: 10))
        XCTAssertEqual(average.label, "—", "A session without a measured entry must not show an average.")
        XCTAssertTrue(app.staticTexts["SESJA NIEAKTYWNA"].exists)
        XCTAssertTrue(app.staticTexts["ZWOLNIJ"].exists)
        XCTAssertFalse(app.buttons["demoButton"].exists)
        XCTAssertFalse(app.staticTexts["DEMO"].exists)

        let scroll = app.scrollViews.firstMatch
        let catalog = app.staticTexts["catalogStatus"]
        reveal(catalog, in: scroll)
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label MATCHES %@", "[0-9]+ odcink.*"), object: catalog)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 10), .completed)
        let coverage = app.buttons["coverageLink"]
        reveal(coverage, in: scroll)
        coverage.tap()
        let poland = app.descendants(matching: .any)["coverage-PL"].firstMatch
        reveal(poland, in: app.collectionViews.firstMatch)
        XCTAssertTrue(poland.label.contains("Polska"))
        XCTAssertTrue(poland.label.contains("odcink"))
        app.navigationBars.buttons.firstMatch.tap()
        let privacy = app.buttons["privacyLink"]
        reveal(privacy, in: scroll)
        privacy.tap()
        let attribution = app.staticTexts["catalogAttribution"]
        reveal(attribution, in: app.collectionViews.firstMatch)
        XCTAssertTrue(attribution.label.contains("OpenStreetMap"))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "data-source-and-privacy"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in scroll: XCUIElement) {
        for _ in 0..<6 {
            if element.isHittable { break }
            scroll.swipeUp()
        }
        XCTAssertTrue(element.isHittable, "The requested control must be visible.")
    }
}
