import XCTest

final class FlowUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        executionTimeAllowance = 900
    }

    func testCompleteSeedFlow() {
        let app = launch("en", exportSuffix: UUID())
        tap(app, "limit-2")
        start(app, batch: false)
        XCTAssertTrue(element(app, "result-did-fit").waitForExistence(timeout: 60))
        tap(app, "page-next")
        let page = element(app, "preview-page-number").label
        tap(app, "zoom-in")
        tap(app, "show-original")
        XCTAssertEqual(element(app, "preview-page-number").label, page)
        tap(app, "show-copy")
        XCTAssertEqual(element(app, "preview-page-number").label, page)

        let confirmation = element(app, "saved-confirmation")
        XCTAssertFalse(confirmation.exists)
        tap(app, "save-pdf")
        let save = app.buttons.matching(identifier: "Save").firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 20))
        if !save.isEnabled {
            let local = app.staticTexts.matching(identifier: "On My iPhone").firstMatch
            if local.waitForExistence(timeout: 5), local.isHittable { local.tap() }
        }
        XCTAssertTrue(save.isEnabled)
        XCTAssertTrue(save.isHittable)
        save.tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(confirmation.label, "Saved to Files.")

        tap(app, "result-back")
        XCTAssertTrue(element(app, "recent-results").waitForExistence(timeout: 10))
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "entry-")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        if !first.isHittable { app.swipeUp() }
        first.tap()
        XCTAssertTrue(element(app, "result-did-fit").waitForExistence(timeout: 10))
        if !confirmation.exists { app.swipeUp() }
        XCTAssertTrue(confirmation.waitForExistence(timeout: 10), app.debugDescription)
        tap(app, "result-back")

        tap(app, "limit-custom")
        let limit = app.textFields.matching(identifier: "custom-limit-input").firstMatch
        XCTAssertTrue(limit.waitForExistence(timeout: 10))
        limit.tap()
        limit.typeText("3.25")
        tap(app, "apply-custom")
        XCTAssertTrue(app.staticTexts.matching(identifier: "Up to 3.25 MB per PDF").firstMatch.waitForExistence(timeout: 10))

        tap(app, "open-rules")
        tap(app, "import-rule")
        let input = app.textFields.matching(identifier: "rule-token-input").firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText("PDFMB1:5000000")
        tap(app, "preview-rule")
        XCTAssertTrue(element(app, "rule-preview-value").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "rule-preview-value").label.contains("5 MB"))
        tap(app, "apply-rule")
        start(app, batch: true)
        XCTAssertTrue(element(app, "batch-title").waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts.matching(identifier: "2 of 2 PDFs fit the limit").firstMatch.exists)
    }

    func testStoreScreenshots() {
        for (language, batchSummary) in [
            ("en", "3 of 3 PDFs fit the limit"),
            ("zh-Hans", "3 / 3 份 PDF 达标"),
            ("zh-Hant", "3 / 3 份 PDF 達標"),
            ("ja", "3 / 3 件が上限内")
        ] {
            let app = launch(language, shots: true)
            let prefix = "store-" + language
            XCTAssertTrue(element(app, "home-screen").waitForExistence(timeout: 10))
            shot(prefix + "-01-home")
            start(app, batch: false)
            XCTAssertTrue(element(app, "result-did-fit").waitForExistence(timeout: 60))
            shot(prefix + "-02-result")
            let resultPage = element(app, "preview-page-number").label
            tap(app, "open-page-comparison")
            let originalPage = element(app, "compare-original-page")
            let copyPage = element(app, "compare-copy-page")
            let excerpt = element(app, "compare-copy-text")
            XCTAssertTrue(excerpt.waitForExistence(timeout: 15), language)
            XCTAssertTrue(excerpt.label.contains("Please approve access to the north survey trail"), excerpt.label)
            XCTAssertEqual(element(app, "compare-page-number").label, resultPage)
            XCTAssertTrue(originalPage.exists && copyPage.exists, language)
            XCTAssertGreaterThan(originalPage.frame.width, 0, language)
            XCTAssertGreaterThan(copyPage.frame.width, 0, language)
            XCTAssertLessThanOrEqual(originalPage.frame.maxX, copyPage.frame.minX, language)
            XCTAssertEqual(originalPage.frame.minY, copyPage.frame.minY, accuracy: 2, language)
            XCTAssertTrue(app.frame.contains(originalPage.frame) && app.frame.contains(copyPage.frame), language)
            XCTAssertTrue(app.frame.contains(excerpt.frame), language)
            shot(prefix + "-03-preview")
            if language == "en" {
                tap(app, "compare-next")
                let nextParagraph = app.descendants(matching: .any).matching(NSPredicate(
                    format: "identifier == %@ AND label CONTAINS %@", "compare-copy-text", "Our team will arrive at the west gate"
                )).firstMatch
                XCTAssertTrue(nextParagraph.waitForExistence(timeout: 10))
            }
            tap(app, "close-page-comparison")
            XCTAssertTrue(excerpt.waitForNonExistence(timeout: 10))
            tap(app, "result-back")
            tap(app, "limit-2")
            start(app, batch: true)
            XCTAssertTrue(element(app, "batch-title").waitForExistence(timeout: 120), language)
            XCTAssertTrue(app.staticTexts[batchSummary].exists, language)
            let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "entry-"))
            XCTAssertEqual(rows.count, 3, language)
            for (index, name) in ["Application.pdf", "Site-plan.pdf", "Field-notes.pdf"].enumerated() {
                let row = rows.element(boundBy: index)
                XCTAssertTrue(row.label.contains(name) && row.label.contains("→"), row.label)
            }
            let totals = element(app, "batch-totals")
            XCTAssertTrue(totals.exists && app.frame.contains(totals.frame), language)
            shot(prefix + "-04-batch")
            tap(app, "batch-home")
            tap(app, "limit-2")
            tap(app, "open-rules")
            tap(app, "settings-share-rule")
            XCTAssertTrue(element(app, "rule-card").waitForExistence(timeout: 10))
            shot(prefix + "-05-rule-card")
            app.terminate()
        }
    }

    func testQualityPresetsCustomAndBatchRetry() {
        let app = launch("en", core: true)
        tap(app, "mode-quality")
        tap(app, "quality-detail")
        XCTAssertTrue(app.buttons["quality-detail"].isSelected)
        tap(app, "quality-balanced")
        XCTAssertTrue(app.buttons["quality-balanced"].isSelected)
        tap(app, "quality-custom")
        let slider = app.sliders["quality-slider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 10))
        if !slider.isHittable { app.swipeUp() }
        XCTAssertTrue(slider.isHittable)
        slider.adjust(toNormalizedSliderPosition: 0.8)
        XCTAssertNotEqual(element(app, "quality-percent").label, "50%")
        shot("paid-01-quality")

        tap(app, "quality-compact")
        tap(app, "choose-pdf")
        tap(app, "seed-core-batch")
        XCTAssertTrue(element(app, "batch-title").waitForExistence(timeout: 120))
        XCTAssertTrue(app.staticTexts["1 of 3 PDFs ready to export"].exists)

        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "entry-"))
        XCTAssertEqual(rows.count, 3)
        rows.element(boundBy: 0).tap()
        XCTAssertTrue(element(app, "result-quality-saved").waitForExistence(timeout: 15))
        XCTAssertTrue(element(app, "result-exact").exists)
        shot("paid-02-quality-result")
        tap(app, "result-back")

        rows.element(boundBy: 1).tap()
        let quality = element(app, "result-quality-no-copy")
        XCTAssertTrue(quality.waitForExistence(timeout: 10))
        XCTAssertEqual(quality.label, "Size first")
        XCTAssertFalse(app.buttons["save-pdf"].exists)
        tap(app, "retry-quality")
        XCTAssertTrue(element(app, "quality-retry-title").waitForExistence(timeout: 10))
        shot("paid-04-quality-retry")
        tap(app, "quality-detail")
        XCTAssertTrue(app.buttons["quality-detail"].isSelected)
        tap(app, "apply-quality-retry")
        XCTAssertTrue(quality.waitForExistence(timeout: 60))
        XCTAssertEqual(quality.label, "Detail first")
        XCTAssertFalse(app.buttons["save-pdf"].exists)
        tap(app, "result-back")

        rows.element(boundBy: 2).tap()
        XCTAssertTrue(app.buttons["recover-pick"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["save-pdf"].exists)
        tap(app, "result-back")
        tap(app, "batch-home")
        tap(app, app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "entry-")).firstMatch.identifier)
        XCTAssertTrue(element(app, "result-quality-saved").waitForExistence(timeout: 10))
    }

    func testPDFLinkDownloadErrorAndCancel() {
        let app = launch("en", core: true)
        tap(app, "open-pdf-link")
        XCTAssertTrue(element(app, "pdf-link-title").waitForExistence(timeout: 10))
        shot("paid-03-pdf-link")

        enterLink("https://example.test/preview", in: app)
        tap(app, "download-pdf-link")
        XCTAssertTrue(app.buttons["link-fallback-files"].waitForExistence(timeout: 15))
        tap(app, "link-back")

        tap(app, "open-pdf-link")
        enterLink("https://example.test/slow.pdf", in: app)
        tap(app, "download-pdf-link")
        XCTAssertTrue(element(app, "link-progress").waitForExistence(timeout: 10))
        shot("paid-05-pdf-download")
        tap(app, "link-cancel")
        XCTAssertTrue(app.textFields["pdf-link-input"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "inline-error").exists)
        tap(app, "link-back")

        tap(app, "open-pdf-link")
        enterLink("https://example.test/linked.pdf", in: app)
        tap(app, "download-pdf-link")
        XCTAssertTrue(element(app, "result-did-fit").waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["save-pdf"].exists)
    }

    private func enterLink(_ link: String, in app: XCUIApplication) {
        let input = app.textFields["pdf-link-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText(link)
    }

    private func launch(_ language: String, shots: Bool = false, core: Bool = false,
                        exportSuffix: UUID? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seed", "-AppleLanguages", "(\(language))", "-AppleLocale",
                               language == "en" ? "en_US" : language]
        if shots { app.launchArguments.append("-store-shots") }
        if core { app.launchArguments.append("-core-ui") }
        if let exportSuffix { app.launchEnvironment["PDFMB_TEST_EXPORT_SUFFIX"] = exportSuffix.uuidString }
        app.launch()
        return app
    }

    private func start(_ app: XCUIApplication, batch: Bool) {
        tap(app, "choose-pdf")
        tap(app, batch ? "seed-batch" : "seed-single")
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func tap(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons.matching(identifier: id).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), id, file: file, line: line)
        for direction in [true, true, false, false, false] where !button.isHittable {
            if direction { app.swipeUp() } else { app.swipeDown() }
        }
        XCTAssertTrue(button.isHittable, id, file: file, line: line)
        button.tap()
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
