import CoreGraphics
import PDFKit
import UIKit
import XCTest

final class CoreTests: XCTestCase {
    func testDecimalMegabytesAndByteBoundary() {
        let en = Locale(identifier: "en_US")
        let fr = Locale(identifier: "fr_FR")
        XCTAssertEqual(Limit.parse("0.10", locale: en), 100_000)
        XCTAssertEqual(Limit.parse("2000", locale: en), 2_000_000_000)
        XCTAssertEqual(Limit.parse("2000.00", locale: en), 2_000_000_000)
        XCTAssertEqual(Limit.parse("3,25", locale: fr), 3_250_000)
        XCTAssertEqual(Limit.parse("0.1", locale: en), Limit.minimum)
        for invalid in ["", "0.09", "2000.01", "2001", "1.001", "2e1", "+2", "2,000", "１", "2."] {
            XCTAssertNil(Limit.parse(invalid, locale: en), invalid)
        }
        XCTAssertTrue(Limit.fits(1_999_999, within: Limit.standard))
        XCTAssertTrue(Limit.fits(2_000_000, within: Limit.standard))
        XCTAssertFalse(Limit.fits(2_000_001, within: Limit.standard))
    }

    func testBudgetsAndRetries() {
        let large = PDFCompressor.allocation(bytes: 2_000_000, remaining: 5, pressure: 1)
        let small = PDFCompressor.allocation(bytes: 2_000_000, remaining: 500, pressure: 1)
        let reduced = PDFCompressor.allocation(bytes: 2_000_000, remaining: 5, pressure: 0.5)
        XCTAssertGreaterThan(large.quality, small.quality)
        XCTAssertGreaterThan(large.dpi, small.dpi)
        XCTAssertGreaterThan(large.quality, reduced.quality)
        XCTAssertGreaterThan(large.dpi, reduced.dpi)
        XCTAssertEqual(PDFCompressor.retryFactor(actual: 8_000_000, limit: 2_000_000), 0.47, accuracy: 0.0001)
        XCTAssertLessThan(PDFCompressor.retryFactor(actual: 6_000_000, limit: 2_000_000),
                          PDFCompressor.retryFactor(actual: 3_000_000, limit: 2_000_000))
        XCTAssertEqual(PDFCompressor.maximumRasterPasses, 4)
    }

    func testSizeReadsReplacementAtTheSameURL() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let candidate = folder.appendingPathComponent("candidate.pdf")
        let first = Data(repeating: 1, count: 2048)
        let replacement = Data(repeating: 2, count: 512)

        try first.write(to: candidate)
        XCTAssertEqual(try candidate.resourceValues(forKeys: [.fileSizeKey]).fileSize, first.count)
        try replacement.write(to: candidate, options: .atomic)
        XCTAssertEqual(try PDFImport.size(candidate), replacement.count)
    }

    func testQualityStrengthIsMonotonicAndPresetsUseSameMapping() {
        for strength in 1...100 {
            let previous = PDFCompressor.allocation(quality: .custom(strength - 1))
            let current = PDFCompressor.allocation(quality: .custom(strength))
            XCTAssertLessThan(current.dpi, previous.dpi)
            XCTAssertLessThan(current.quality, previous.quality)
        }
        for preset in CompressionQuality.presets {
            let standard = PDFCompressor.allocation(quality: preset)
            let custom = PDFCompressor.allocation(quality: .custom(preset.strength))
            XCTAssertEqual(standard.dpi, custom.dpi)
            XCTAssertEqual(standard.quality, custom.quality)
        }
        XCTAssertEqual(CompressionQuality.custom(-5).strength, 0)
        XCTAssertEqual(CompressionQuality.custom(101).strength, 100)
    }

    func testQualityStructuralRewritePublishesSmallerCopyWithSelectableText() throws {
        try withFolder { folder in
            let source = folder.appendingPathComponent("contract.pdf")
            let output = folder.appendingPathComponent("compressed.pdf")
            let bounds = CGRect(x: 0, y: 0, width: 240, height: 340)
            let text = "Selectable contract clause"
            var original = UIGraphicsPDFRenderer(bounds: bounds).pdfData { renderer in
                renderer.beginPage()
                (text as NSString).draw(at: CGPoint(x: 15, y: 20),
                                        withAttributes: [.font: UIFont.systemFont(ofSize: 13)])
            }
            let trailer = try XCTUnwrap(original.range(of: Data("startxref".utf8), options: .backwards))
            original.insert(contentsOf: Data(repeating: 10, count: 48 * 1024), at: trailer.lowerBound)
            try original.write(to: source)

            let mode = CompressionMode.quality(.custom(100))
            let result = try PDFCompressor.compress(source, to: output, mode: mode)
            XCTAssertTrue(result.canExport)
            XCTAssertEqual(result.mode, mode)
            XCTAssertEqual(result.inputBytes, original.count)
            XCTAssertLessThan(result.outputBytes, result.inputBytes)
            XCTAssertEqual(try PDFImport.size(output), result.outputBytes)
            let copied = try XCTUnwrap(PDFDocument(url: output))
            XCTAssertEqual(copied.pageCount, 1)
            XCTAssertFalse(copied.findString(text, withOptions: []).isEmpty)
            XCTAssertEqual(try Data(contentsOf: source), original)
        }
    }

    func testQualityLedgerEligibilityAndLegacyHistoryDecode() throws {
        let file = URL(fileURLWithPath: "/out.pdf")
        let legacy = Data("""
            {"schema":1,"limit":2000000,"recent":[{"id":"03F9F6D5-18BF-448F-AB5D-2145959DB415",
            "name":"old.pdf","date":0,
            "result":{"inputBytes":3000000,"outputBytes":2000000,"pageCount":2,"limit":2000000,
            "content":"text","unchanged":false}}],"ledger":{"total":0,"savedIDs":[]}}
            """.utf8)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: legacy) as? [String: Any])
        json["ledger"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ExportLedger()))
        var history = try JSONDecoder().decode(Workspace.Index.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(history.mode)
        var old = try XCTUnwrap(history.recent.first)
        old.output = file
        XCTAssertEqual(old.mode, .targetBytes(2_000_000))
        XCTAssertEqual(old.exportable, file)

        let over = PDFCompression(inputBytes: 3_000_000, outputBytes: 2_000_001,
                                  pageCount: 2, mode: .standard, content: .text, unchanged: false)
        XCTAssertNil(Entry(name: "over.pdf", result: over, output: file).exportable)
        let mode = CompressionMode.quality(.custom(75))
        let quality = PDFCompression(inputBytes: 3_000_000, outputBytes: 2_000_001,
                                      pageCount: 2, mode: mode, content: .text, unchanged: false)
        XCTAssertFalse(quality.fits)
        XCTAssertTrue(quality.canExport)
        XCTAssertEqual(Entry(name: "quality.pdf", result: quality, output: file).exportable, file)
        let unchanged = PDFCompression(inputBytes: 100, outputBytes: 100, pageCount: 1,
                                        mode: .quality(.detail), content: .scan, unchanged: true)
        XCTAssertNil(Entry(name: "same.pdf", result: unchanged, output: file).exportable)
        history.mode = mode
        history.recent.append(Entry(name: "quality.pdf", result: quality, output: file, requestedMode: mode))
        let reopened = try JSONDecoder().decode(Workspace.Index.self, from: JSONEncoder().encode(history))
        XCTAssertEqual(reopened.mode, mode)
        XCTAssertEqual(reopened.recent.last?.mode, mode)
        XCTAssertEqual(reopened.recent.last?.exportable, file)
    }

    @MainActor
    func testShareExtensionKeepsTheTwoMBDefaultAndExposesQuality() throws {
        let controller = ShareViewController()
        controller.loadViewIfNeeded()
        func element(in view: UIView, id: String) -> UIView? {
            if view.accessibilityIdentifier == id { return view }
            return view.subviews.lazy.compactMap { element(in: $0, id: id) }.first
        }
        let modes = try XCTUnwrap(element(in: controller.view, id: "extension-mode") as? UISegmentedControl)
        let limits = try XCTUnwrap(element(in: controller.view, id: "extension-limit") as? UISegmentedControl)
        let quality = try XCTUnwrap(element(in: controller.view, id: "extension-quality") as? UIButton)
        XCTAssertEqual(modes.selectedSegmentIndex, 0)
        XCTAssertEqual(limits.selectedSegmentIndex, 0)
        XCTAssertEqual(limits.titleForSegment(at: 0), Limit.label(2_000_000))
        XCTAssertTrue(quality.isHidden)
        XCTAssertFalse(limits.isHidden)

        let actions = try XCTUnwrap(modes.actions(forTarget: controller, forControlEvent: .valueChanged))
        XCTAssertEqual(actions.count, 1)
        let action = NSSelectorFromString(try XCTUnwrap(actions.first))
        XCTAssertTrue(controller.responds(to: action))
        guard controller.responds(to: action) else { return }
        modes.selectedSegmentIndex = 1
        _ = controller.perform(action)
        XCTAssertTrue(limits.isHidden)
        XCTAssertFalse(quality.isHidden)
        XCTAssertEqual(quality.title(for: .normal), CompressionQuality.balanced.label)
        XCTAssertEqual(quality.menu?.children.count, 4)

        modes.selectedSegmentIndex = 0
        _ = controller.perform(action)
        XCTAssertTrue(quality.isHidden)
        XCTAssertFalse(limits.isHidden)
        XCTAssertEqual(limits.selectedSegmentIndex, 0)
    }

    func testRuleValidationAndRoundTrip() {
        for value in [Limit.minimum, 1_999_999, Limit.standard, Limit.maximum] {
            XCTAssertEqual(Rule.decode(Rule.encode(value)), value)
        }
        for bad in ["", "PDFMB2:2000000", "PDFMB1:", "PDFMB1:0999999", "PDFMB1:+2000000",
                    "PDFMB1:200 000", "PDFMB1:2000000\n", "PDFMB1:２００００００",
                    "PDFMB1:99999", "PDFMB1:2000000001", "PDFMB1:" + String(repeating: "9", count: 60)] {
            XCTAssertNil(Rule.decode(bad), bad)
        }
    }

    func testEncryptedPDFIsRejected() throws {
        try withFolder { folder in
            let source = folder.appendingPathComponent("encrypted.pdf")
            let output = folder.appendingPathComponent("out.pdf")
            let bounds = CGRect(x: 0, y: 0, width: 200, height: 300)
            let settings = UIGraphicsPDFRendererFormat()
            settings.documentInfo = [kCGPDFContextUserPassword as String: "not-shared",
                                     kCGPDFContextOwnerPassword as String: "owner"]
            try UIGraphicsPDFRenderer(bounds: bounds, format: settings).writePDF(to: source) { context in
                context.beginPage()
                ("Locked application" as NSString).draw(at: CGPoint(x: 15, y: 20), withAttributes: nil)
            }
            XCTAssertTrue(try XCTUnwrap(PDFDocument(url: source)).isEncrypted)
            XCTAssertThrowsError(try PDFCompressor.compress(source, to: output, limit: Limit.standard)) {
                XCTAssertEqual($0 as? Issue, .protectedPDF)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        }
    }

    func testWithinLimitCopiesExactBytesAndPreservesOriginal() throws {
        try withFolder { folder in
            let source = folder.appendingPathComponent("source.pdf")
            let output = folder.appendingPathComponent("copy.pdf")
            let bounds = CGRect(x: 0, y: 0, width: 240, height: 340)
            try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: source) { context in
                for number in 1...3 {
                    context.beginPage()
                    ("Application page \(number)" as NSString).draw(at: CGPoint(x: 10, y: 20),
                                                                  withAttributes: [.font: UIFont.systemFont(ofSize: 13)])
                }
            }
            let before = try Data(contentsOf: source)
            let result = try PDFCompressor.compress(source, to: output, limit: Limit.standard)
            XCTAssertTrue(result.fits)
            XCTAssertTrue(result.unchanged)
            XCTAssertEqual(result.pageCount, 3)
            XCTAssertEqual(result.content, .text)
            XCTAssertEqual(result.savedBytes, 0)
            XCTAssertEqual(try Data(contentsOf: source), before)
            XCTAssertEqual(try Data(contentsOf: output), before)
        }
    }

    func testMilestonesTriggerOnceAndExportsDeduplicate() {
        var ledger = ExportLedger()
        let first = UUID()
        XCTAssertTrue(ledger.record(first, saved: 100_000_000))
        XCTAssertFalse(ledger.record(first, saved: 100_000_000))
        XCTAssertEqual(ledger.visibleMilestones, [100_000_000])
        ledger.dismiss(100_000_000)
        ledger.record(UUID(), saved: 900_000_000)
        XCTAssertEqual(ledger.visibleMilestones, [1_000_000_000])
        ledger.dismiss(1_000_000_000)
        ledger.record(UUID(), saved: 1)
        XCTAssertTrue(ledger.visibleMilestones.isEmpty)
        XCTAssertEqual(ledger.total, 1_000_000_001)
    }

    func testReviewRequiresThreeDaysAndFiveExportsAndVersionCooldown() {
        var ledger = ExportLedger()
        let today = Date(timeIntervalSince1970: 1_700_000_000)
        let tomorrow = today.addingTimeInterval(86_400)
        let third = today.addingTimeInterval(172_800)
        for _ in 0..<4 { ledger.record(UUID(), saved: 0, date: today) }
        ledger.record(UUID(), saved: 0, date: tomorrow)
        XCTAssertFalse(ledger.eligible(version: "1", date: tomorrow))
        ledger.record(UUID(), saved: 0, date: third)
        XCTAssertTrue(ledger.request(version: "1", date: third))
        XCTAssertFalse(ledger.request(version: "1", date: third.addingTimeInterval(100 * 86_400)))
        XCTAssertFalse(ledger.request(version: "2", date: third))
        XCTAssertTrue(ledger.request(version: "2", date: third.addingTimeInterval(91 * 86_400)))
    }

    private func withFolder(_ test: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try test(folder)
    }
}
