import CryptoKit
import PDFKit
import UIKit
import XCTest

final class EffectSampleTests: XCTestCase {
    private enum Sample: String, CaseIterable {
        case scan = "grayscale-scan-noise"
        case text = "small-vector-text"
        case photo = "large-photo-page"
        case mixed = "mixed-text-photo"
        case long = "10-page-document"
        case alpha = "transparent-art"

        var pages: Int { self == .long ? 10 : 1 }
        var containsText: Bool { self == .text || self == .mixed || self == .long }
        var comparisonPage: Int { pages - 1 }
        var cap: Int {
            switch self {
            case .scan: return 350_000
            case .text: return 100_000
            case .photo, .alpha: return 850_000
            case .mixed: return 1_600_000
            case .long: return 4_500_000
            }
        }
    }

    private let paper = CGRect(x: 0, y: 0, width: 612, height: 792)

    func testEffectSamples() async throws {
        var evidence = EffectEvidence()
        for sample in Sample.allCases {
            let target = "≤ \(sample.cap) B, \(sample.pages) page(s), PSNR ≥ 18 dB"
                + (sample.containsText ? ", selectable text retained" : "")
                + (sample == .text ? "" : ", smaller than input")
            await evidence.sample(sample.rawValue, target: target, test: self) { folder, originalBytes, outputBytes in
                let original = folder.appendingPathComponent("original.pdf")
                let output = folder.appendingPathComponent("compressed.pdf")
                try write(sample, to: original)
                let inputSize = try EffectEvidence.size(original)
                originalBytes = inputSize
                let result = try compressWithDiagnostics(original, to: output, limit: sample.cap, sample: sample.rawValue)
                let size = try EffectEvidence.size(output)
                outputBytes = size
                let before = try XCTUnwrap(PDFDocument(url: original))
                let after = try XCTUnwrap(PDFDocument(url: output))
                var textOK = true
                if sample.containsText {
                    for index in 0..<sample.pages {
                        let line = token(index)
                        textOK = textOK && before.page(at: index)?.string?.contains(line) == true
                            && after.page(at: index)?.string?.contains(line) == true
                    }
                }
                let passed = size <= Int64(sample.cap) && (sample == .text || size < inputSize)
                    && result.fits && Int64(result.inputBytes) == inputSize && Int64(result.outputBytes) == size
                    && before.pageCount == sample.pages && after.pageCount == sample.pages && textOK
                let a = try raster(before, page: sample.comparisonPage)
                let b = try raster(after, page: sample.comparisonPage)
                return try EffectPixels.comparison(a, b, passed: passed, minimumPSNR: 18,
                                                   detail: "Page \(sample.comparisonPage + 1) • 144 dpi")
            }
        }
        try evidence.finish(self)
    }

    func testMixedPageFitsThirtyPercentWithSearchableTextAndReadableImage() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("original.pdf")
        let output = folder.appendingPathComponent("compressed.pdf")
        try write(.mixed, to: original)

        let limit = Int(try EffectEvidence.size(original) * 3 / 10)
        let result = try compressWithDiagnostics(original, to: output, limit: limit, sample: "mixed-text-photo-30-percent")
        XCTAssertTrue(result.fits)
        XCTAssertLessThanOrEqual(try EffectEvidence.size(output), Int64(limit))
        XCTAssertEqual(result.content, .text)

        let before = try XCTUnwrap(PDFDocument(url: original))
        let after = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(after.pageCount, 1)
        XCTAssertTrue(try XCTUnwrap(after.page(at: 0)?.string).contains(token(0)))
        XCTAssertFalse(after.findString(token(0), withOptions: []).isEmpty)
        let comparison = try EffectPixels.comparison(raster(before, page: 0), raster(after, page: 0),
                                                     passed: true, minimumPSNR: 18)
        XCTAssertGreaterThanOrEqual(comparison.error, 18)
    }

    private func compressWithDiagnostics(_ source: URL, to output: URL, limit: Int, sample: String) throws -> PDFCompression {
        var trace: [String] = []
        defer {
            let report = trace.map { "[PDFCompression \(sample)] \($0)" }.joined(separator: "\n")
            print(report)
            let attachment = XCTAttachment(string: report)
            attachment.name = "compression-\(sample)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        do {
            return try PDFCompressor.compress(source, to: output, limit: limit, diagnostics: { trace.append($0) })
        } catch {
            trace.append("compression threw \(error)")
            throw error
        }
    }

    func testQualityScansAndPhotosUseMeasuredSmallerCopies() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for sample in [Sample.scan, .photo] {
            let source = folder.appendingPathComponent(sample.rawValue + ".pdf")
            try write(sample, to: source)
            let digest = SHA256.hash(data: try Data(contentsOf: source))
            var sizes: [Int] = []
            for quality in CompressionQuality.presets {
                let output = folder.appendingPathComponent("\(sample.rawValue)-\(quality.strength).pdf")
                let result = try PDFCompressor.compress(source, to: output, mode: .quality(quality))
                XCTAssertTrue(result.canExport, sample.rawValue)
                XCTAssertFalse(result.fits)
                XCTAssertLessThan(result.outputBytes, result.inputBytes)
                XCTAssertEqual(try PDFImport.size(output), result.outputBytes)
                XCTAssertEqual(result.mode, .quality(quality))
                XCTAssertEqual(PDFDocument(url: output)?.pageCount, 1)
                sizes.append(result.outputBytes)
            }
            XCTAssertGreaterThan(sizes[0], sizes[1])
            XCTAssertGreaterThan(sizes[1], sizes[2])
            XCTAssertEqual(SHA256.hash(data: try Data(contentsOf: source)), digest)
        }
    }

    func testQualityPureTextKeepsSelectableContractText() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("text.pdf")
        let output = folder.appendingPathComponent("result.pdf")
        try write(.text, to: source)
        let digest = SHA256.hash(data: try Data(contentsOf: source))
        let result = try PDFCompressor.compress(source, to: output, mode: .quality(.compact))
        XCTAssertEqual(result.content, .text)
        XCTAssertEqual(result.canExport, FileManager.default.fileExists(atPath: output.path))
        if result.canExport {
            XCTAssertLessThan(try PDFImport.size(output), result.inputBytes)
            let document = try XCTUnwrap(PDFDocument(url: output))
            XCTAssertFalse(document.findString(token(0), withOptions: []).isEmpty)
        } else {
            XCTAssertTrue(result.unchanged)
        }
        XCTAssertEqual(SHA256.hash(data: try Data(contentsOf: source)), digest)
    }

    func testQualityMixedContractPreservesRotatedPageAndLinks() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let draft = folder.appendingPathComponent("draft.pdf")
        let text = folder.appendingPathComponent("text.pdf")
        let input = folder.appendingPathComponent("contract.pdf")
        let output = folder.appendingPathComponent("result.pdf")
        try write(.mixed, to: draft)
        try write(.text, to: text)
        let original = try XCTUnwrap(PDFDocument(url: draft))
        let first = try XCTUnwrap(original.page(at: 0))
        let textDocument = try XCTUnwrap(PDFDocument(url: text))
        let second = try XCTUnwrap(textDocument.page(at: 0)?.copy() as? PDFPage)
        second.rotation = 90
        original.insert(second, at: 1)
        let point = CGPoint(x: 30, y: 75)
        let destination = PDFDestination(page: second, at: point)
        let root = PDFOutline()
        let bookmark = PDFOutline()
        bookmark.label = "Terms"
        bookmark.destination = destination
        root.insertChild(bookmark, at: 0)
        let returnPoint = PDFDestination(page: first, at: CGPoint(x: 20, y: 40))
        let cover = PDFOutline()
        cover.label = "Cover"
        cover.destination = returnPoint
        root.insertChild(cover, at: 1)
        original.outlineRoot = root
        let link = PDFAnnotation(bounds: CGRect(x: 20, y: 20, width: 70, height: 20), forType: .link, withProperties: nil)
        link.action = PDFActionGoTo(destination: destination)
        first.addAnnotation(link)
        let external = PDFAnnotation(bounds: CGRect(x: 20, y: 50, width: 70, height: 20), forType: .link, withProperties: nil)
        let url = try XCTUnwrap(URL(string: "https://example.test/terms"))
        external.action = PDFActionURL(url: url)
        first.addAnnotation(external)
        let returnLink = PDFAnnotation(bounds: CGRect(x: 20, y: 80, width: 70, height: 20), forType: .link, withProperties: nil)
        returnLink.destination = returnPoint
        second.addAnnotation(returnLink)
        XCTAssertTrue(original.write(to: input))
        let digest = SHA256.hash(data: try Data(contentsOf: input))

        let result = try PDFCompressor.compress(input, to: output, mode: .quality(.compact))
        XCTAssertTrue(result.canExport)
        XCTAssertEqual(result.content, .text)
        XCTAssertEqual(try PDFImport.size(output), result.outputBytes)
        let compressed = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(compressed.pageCount, 2)
        XCTAssertEqual(compressed.page(at: 0)?.rotation, 0)
        XCTAssertEqual(compressed.page(at: 1)?.rotation, 90)
        XCTAssertEqual(compressed.page(at: 1)?.bounds(for: .mediaBox), second.bounds(for: .mediaBox))
        XCTAssertFalse(compressed.findString(token(0), withOptions: []).isEmpty)
        let outline = try XCTUnwrap(compressed.outlineRoot?.child(at: 0))
        XCTAssertEqual(outline.label, "Terms")
        let bookmarkPage = try XCTUnwrap((outline.action as? PDFActionGoTo)?.destination.page ?? outline.destination?.page)
        XCTAssertEqual(compressed.index(for: bookmarkPage), 1)
        let coverOutline = try XCTUnwrap(compressed.outlineRoot?.child(at: 1))
        let coverPage = try XCTUnwrap((coverOutline.action as? PDFActionGoTo)?.destination.page ?? coverOutline.destination?.page)
        XCTAssertEqual(compressed.index(for: coverPage), 0)
        let annotations = try XCTUnwrap(compressed.page(at: 0)?.annotations)
        let jump = try XCTUnwrap(annotations.compactMap { ($0.action as? PDFActionGoTo)?.destination ?? $0.destination }.first)
        XCTAssertEqual(compressed.index(for: try XCTUnwrap(jump.page)), 1)
        XCTAssertTrue(annotations.contains { ($0.action as? PDFActionURL)?.url == url })
        let back = try XCTUnwrap(compressed.page(at: 1)?.annotations.compactMap {
            (($0.action as? PDFActionGoTo)?.destination ?? $0.destination)?.page
        }.first)
        XCTAssertEqual(compressed.index(for: back), 0)
        XCTAssertEqual(SHA256.hash(data: try Data(contentsOf: input)), digest)
    }

    private func token(_ page: Int) -> String { "Selectable audit line \(page + 1)" }

    private func write(_ sample: Sample, to url: URL) throws {
        let images = try (0..<(sample == .long ? 2 : 1)).map { index -> UIImage? in
            guard sample != .text else { return nil }
            return try artwork(gray: sample == .scan, transparent: sample == .alpha, variant: index)
        }
        let renderer = UIGraphicsPDFRenderer(bounds: paper)
        try renderer.writePDF(to: url) { pdf in
            for index in 0..<sample.pages {
                pdf.beginPage()
                UIColor.white.setFill()
                pdf.cgContext.fill(paper)
                if let image = images[index % images.count] {
                    let rect = sample.containsText
                        ? CGRect(x: 45, y: 170, width: 522, height: 510)
                        : paper.insetBy(dx: 25, dy: 35)
                    image.draw(in: rect)
                }
                if sample.containsText {
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.monospacedSystemFont(ofSize: 6, weight: .regular),
                        .foregroundColor: UIColor.black
                    ]
                    for line in 0..<(sample == .text ? 74 : 11) {
                        let string = "\(token(index))  •  0123456789  ABCDEFGHIJKLMNOPQRSTUVWXYZ  row \(line)"
                        (string as NSString).draw(at: CGPoint(x: 60, y: 45 + line * 9), withAttributes: attrs)
                    }
                }
            }
        }
    }

    private func artwork(gray: Bool, transparent: Bool, variant: Int) throws -> UIImage {
        let width = 1500, height = 1700
        let context = try EffectPixels.context(width, height)
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        var seed = UInt32(54081 + variant)
        for y in 0..<height {
            let v = Double(y) / Double(height)
            for x in 0..<width {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let noise = Int(seed >> 24) - 128
                let offset = (y * width + x) * 4
                if gray {
                    let ink = y % 63 < 10 && x > 120 && x < width - 160 && (x / 18 + y / 63) % 7 != 0
                    let level = UInt8(clamping: (ink ? 62 : 228) + noise / 5)
                    pixels[offset] = level
                    pixels[offset + 1] = level
                    pixels[offset + 2] = level
                    pixels[offset + 3] = 255
                    continue
                }
                let u = Double(x) / Double(width)
                let sky = v < (0.46 + 0.08 * sin(u * 17) + 0.025 * cos(u * 53))
                let red = sky ? 163 - Int(v * 110) : 45
                let green = sky ? 190 : 96 + Int(u * 55)
                let blue = sky ? 225 : 58 + Int(v * 55)
                let alpha = transparent ? min(255, max(0, Int((0.72 - hypot(u - 0.60, v - 0.48)) * 485))) : 255
                let grain = noise / 3
                pixels[offset] = UInt8(clamping: (red + grain) * alpha / 255)
                pixels[offset + 1] = UInt8(clamping: (green + grain) * alpha / 255)
                pixels[offset + 2] = UInt8(clamping: (blue + grain) * alpha / 255)
                pixels[offset + 3] = UInt8(alpha)
            }
        }
        return UIImage(cgImage: try XCTUnwrap(context.makeImage()))
    }

    private func raster(_ pdf: PDFDocument, page index: Int) throws -> CGImage {
        let page = try XCTUnwrap(pdf.page(at: index))
        let bounds = page.bounds(for: .mediaBox)
        let bitmap = try EffectPixels.context(Int(bounds.width * 2), Int(bounds.height * 2))
        bitmap.setFillColor(CGColor(gray: 1, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height))
        bitmap.scaleBy(x: 2, y: 2)
        bitmap.translateBy(x: -bounds.minX, y: -bounds.minY)
        page.draw(with: .mediaBox, to: bitmap)
        return try XCTUnwrap(bitmap.makeImage())
    }
}
