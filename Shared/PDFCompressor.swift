import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

struct PDFCompression: Codable, Sendable {
    enum Content: String, Codable, Sendable { case text, scan, raster }

    let inputBytes: Int
    let outputBytes: Int
    let pageCount: Int
    let mode: CompressionMode
    let content: Content
    let unchanged: Bool

    var quality: CompressionQuality? {
        if case .quality(let value) = mode { return value }
        return nil
    }
    var fits: Bool {
        guard case .targetBytes(let limit) = mode else { return false }
        return Limit.fits(outputBytes, within: limit)
    }
    var canExport: Bool { quality == nil ? fits : !unchanged && outputBytes > 0 && outputBytes < inputBytes }
    var excessBytes: Int {
        guard case .targetBytes(let limit) = mode else { return 0 }
        return max(0, outputBytes - limit)
    }
    var savedBytes: Int { max(0, inputBytes - outputBytes) }
    var savedPercent: Int { Int((100 * Double(savedBytes) / Double(max(1, inputBytes))).rounded()) }

    init(inputBytes: Int, outputBytes: Int, pageCount: Int, mode: CompressionMode, content: Content, unchanged: Bool) {
        self.inputBytes = inputBytes
        self.outputBytes = outputBytes
        self.pageCount = pageCount
        self.mode = mode
        self.content = content
        self.unchanged = unchanged
    }

    private enum CodingKeys: String, CodingKey { case inputBytes, outputBytes, pageCount, mode, content, unchanged }
    private enum LegacyKeys: String, CodingKey { case limit }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        inputBytes = try fields.decode(Int.self, forKey: .inputBytes)
        outputBytes = try fields.decode(Int.self, forKey: .outputBytes)
        pageCount = try fields.decode(Int.self, forKey: .pageCount)
        content = try fields.decode(Content.self, forKey: .content)
        unchanged = try fields.decode(Bool.self, forKey: .unchanged)
        if let encoded = try fields.decodeIfPresent(CompressionMode.self, forKey: .mode) {
            mode = encoded
        } else {
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            mode = .targetBytes(try legacy.decode(Int.self, forKey: .limit))
        }
    }
}

private final class LargeImageSearch {
    private let operators: CGPDFOperatorTableRef
    private var found = false
    private var minimumPixels = 250_000.0
    private var activeForms: Set<CGPDFStreamRef> = []

    init?() {
        guard let operators = CGPDFOperatorTableCreate() else { return nil }
        self.operators = operators
        CGPDFOperatorTableSetCallback(operators, "Do") { scanner, info in
            guard let info else { return }
            let search = Unmanaged<LargeImageSearch>.fromOpaque(info).takeUnretainedValue()
            search.inspectImage(in: scanner)
        }
    }

    deinit { CGPDFOperatorTableRelease(operators) }

    func containsLargeImage(in page: CGPDFPage, minimumPixels: Double = 250_000) -> Bool {
        found = false
        self.minimumPixels = minimumPixels
        let content = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(content) }
        scan(content)
        return found
    }

    private func scan(_ content: CGPDFContentStreamRef) {
        let scanner = CGPDFScannerCreate(content, operators, Unmanaged.passUnretained(self).toOpaque())
        defer { CGPDFScannerRelease(scanner) }
        _ = CGPDFScannerScan(scanner)
    }

    private func inspectImage(in scanner: CGPDFScannerRef) {
        var name: UnsafePointer<CChar>?
        var stream: CGPDFStreamRef?
        var subtype: UnsafePointer<CChar>?
        let content = CGPDFScannerGetContentStream(scanner)
        guard CGPDFScannerPopName(scanner, &name), let name,
              let object = CGPDFContentStreamGetResource(content, "XObject", name),
              CGPDFObjectGetValue(object, .stream, &stream), let stream,
              let dictionary = CGPDFStreamGetDictionary(stream),
              CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype else { return }

        switch String(cString: subtype) {
        case "Image":
            var width: CGPDFInteger = 0, height: CGPDFInteger = 0
            found = CGPDFDictionaryGetInteger(dictionary, "Width", &width)
                && CGPDFDictionaryGetInteger(dictionary, "Height", &height)
                && width > 0 && height > 0 && Double(width) * Double(height) >= minimumPixels
        case "Form":
            guard activeForms.count < 64, activeForms.insert(stream).inserted else { return }
            defer { activeForms.remove(stream) }
            var resources: CGPDFDictionaryRef?
            _ = CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources)
            let form = CGPDFContentStreamCreateWithStream(stream, resources ?? dictionary, content)
            defer { CGPDFContentStreamRelease(form) }
            scan(form)
        default:
            break
        }
        if found { CGPDFScannerStop(scanner) }
    }
}

enum PDFProgress: Sendable {
    case reading, checking(Int, Int), optimizing, verifying(Int, Int), rendering(Int, Int, Int)
}

enum PDFCompressor {
    static let maximumRasterPasses = 4
    private static let maxPixels = 8_000_000.0
    private static let maxSide = 4_096.0

    struct PageBudget {
        let quality: Double
        let dpi: Double
    }

    static func allocation(bytes: Int, remaining: Int, pressure: Double) -> PageBudget {
        let perPage = Double(max(0, bytes)) / Double(max(1, remaining))
        let density = sqrt(perPage / 100_000)
        return PageBudget(quality: min(0.92, max(0.08, 0.72 * density * pressure)),
                          dpi: min(215, max(48, 153 * sqrt(density) * sqrt(pressure))))
    }

    static func allocation(quality: CompressionQuality) -> PageBudget {
        let strength = Double(quality.strength) / 100
        return PageBudget(quality: 0.94 - 0.74 * strength, dpi: 240 - 168 * strength)
    }

    static func retryFactor(actual: Int, limit: Int) -> Double {
        min(0.88, max(0.24, sqrt(Double(max(1, limit)) / Double(max(1, actual))) * 0.94))
    }

    static func open(_ url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else { throw Issue.invalidPDF }
        guard !document.isEncrypted, !document.isLocked, document.allowsCopying else { throw Issue.protectedPDF }
        guard document.pageCount > 0 else { throw Issue.invalidPDF }
        return document
    }

    static func compress(_ source: URL, to output: URL, limit: Int, allowRasterization: Bool = false,
                         diagnostics: ((String) -> Void)? = nil,
                         progress: (PDFProgress) -> Void = { _ in }) throws -> PDFCompression {
        try compress(source, to: output, mode: .targetBytes(limit), allowRasterization: allowRasterization,
                     diagnostics: diagnostics, progress: progress)
    }

    static func compress(_ source: URL, to output: URL, mode: CompressionMode, allowRasterization: Bool = false,
                         diagnostics: ((String) -> Void)? = nil,
                         progress: (PDFProgress) -> Void = { _ in }) throws -> PDFCompression {
        if case .targetBytes(let bytes) = mode, !(Limit.minimum...Limit.maximum).contains(bytes) {
            throw Issue.invalidLimit
        }
        try Task.checkCancellation()
        progress(.reading)
        let document = try open(source)
        let originalBytes = try PDFImport.size(source)
        let pages = document.pageCount
        var scannedPages: [Int] = []
        var hasText = false
        var hasAnnotations = false
        if let catalog = document.documentRef?.catalog {
            var object: CGPDFObjectRef?
            if CGPDFDictionaryGetObject(catalog, "AcroForm", &object)
                || CGPDFDictionaryGetObject(catalog, "Perms", &object) { throw Issue.interactivePDF }
        }

        for index in 0..<pages {
            try Task.checkCancellation()
            progress(.checking(index + 1, pages))
            let info = try autoreleasepool {
                guard let page = document.page(at: index), page.pageRef != nil else { throw Issue.invalidPDF }
                let annotations = page.annotations
                if annotations.contains(where: {
                    let type = $0.type?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    return type == "Widget" || type == "Signature"
                }) { throw Issue.interactivePDF }
                let crop = page.bounds(for: .cropBox), media = page.bounds(for: .mediaBox)
                for box in [crop, media] {
                    guard box.origin.x.isFinite, box.origin.y.isFinite, box.width.isFinite, box.height.isFinite,
                          box.width > 0, box.height > 0 else { throw Issue.invalidPDF }
                }
                return (text: page.numberOfCharacters > 0, annotations: !annotations.isEmpty)
            }
            hasText = hasText || info.text
            hasAnnotations = hasAnnotations || info.annotations
            if !info.text, !info.annotations { scannedPages.append(index) }
        }

        let files = FileManager.default
        let candidate = output.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? files.removeItem(at: candidate) }
        var outputType: PDFCompression.Content = hasText ? .text : .scan
        var smallest = originalBytes
        var published = false
        var completed = false
        var winner = "original"
        defer { if published && !completed { try? files.removeItem(at: output) } }

        func retain(_ bytes: Int, _ type: PDFCompression.Content, from file: URL) throws {
            try Task.checkCancellation()
            if published {
                _ = try files.replaceItemAt(output, withItemAt: file)
            } else {
                try files.moveItem(at: file, to: output)
                published = true
            }
            smallest = bytes
            outputType = type
        }

        if case .quality(let quality) = mode {
            func retainQualityCandidate(preserveText: Bool, rebuilt: Set<Int> = []) throws {
                try Task.checkCancellation()
                guard files.fileExists(atPath: candidate.path) else { return }
                let bytes = try PDFImport.size(candidate)
                guard bytes > 0, bytes < smallest,
                      try verify(candidate, against: document, preserveText: preserveText,
                                 rebuiltPages: rebuilt, preserveStructure: true, progress: progress) else { return }
                try retain(bytes, preserveText ? outputType : .raster, from: candidate)
            }

            let budget = allocation(quality: quality)
            let search = LargeImageSearch()
            let scanSet = Set(scannedPages)
            let images = try (0..<pages).filter { index in
                try Task.checkCancellation()
                return autoreleasepool {
                    guard let reference = document.page(at: index)?.pageRef else { return false }
                    return search?.containsLargeImage(in: reference, minimumPixels: !hasText || scanSet.contains(index) ? 1 : 250_000)
                        ?? false
                }
            }
            if !images.isEmpty, hasText {
                let stage = candidate.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".pdf")
                defer { try? files.removeItem(at: stage) }
                _ = try renderTextPages(in: document, indices: images, to: stage, limit: 0, pressure: 1,
                                        pass: 1, fixedBudget: budget, progress: progress)
                _ = try replacePages(in: source, count: pages, indices: images, with: stage, to: candidate,
                                     preservePageBoxes: true, progress: progress)
                try retainQualityCandidate(preserveText: true, rebuilt: Set(images))
            } else if !images.isEmpty {
                try renderQualityImages(document, source: source, to: candidate, indices: images,
                                        budget: budget, preserveText: true, progress: progress)
                try retainQualityCandidate(preserveText: true)
            }
            if !published {
                try Task.checkCancellation()
                if files.fileExists(atPath: candidate.path) { try files.removeItem(at: candidate) }
                progress(.optimizing)
                let written = try autoreleasepool {
                    guard let fresh = PDFDocument(url: source) else { throw Issue.invalidPDF }
                    return fresh.write(to: candidate)
                }
                if written {
                    try retainQualityCandidate(preserveText: true)
                }
            }
            if !published, hasText, allowRasterization {
                try? files.removeItem(at: candidate)
                try renderQualityImages(document, source: source, to: candidate, indices: Array(0..<pages),
                                        budget: budget, preserveText: false, progress: progress)
                try retainQualityCandidate(preserveText: false)
            }
        } else if case .targetBytes(let limit) = mode, !Limit.fits(originalBytes, within: limit) {
            diagnostics?("target=\(limit) B input=\(originalBytes) B pages=\(pages) text=\(hasText) scanOnly=\(scannedPages.count)")

            @discardableResult
            func consider(_ file: URL, as label: String, type: PDFCompression.Content, preserveText: Bool = true,
                          rebuilt: Set<Int> = [], preserveStructure: Bool = false) throws -> Int? {
                try Task.checkCancellation()
                guard files.fileExists(atPath: file.path) else {
                    diagnostics?("\(label) bytes=unavailable validation=skipped discarded: no candidate file")
                    return nil
                }
                let bytes = try PDFImport.size(file)
                guard bytes > 0, bytes < smallest else {
                    diagnostics?("\(label) bytes=\(bytes) B validation=skipped discarded: empty or not smaller than \(winner) (\(smallest) B)")
                    return bytes
                }
                if let failure = try verificationFailure(file, against: document, preserveText: preserveText,
                                                         rebuiltPages: rebuilt, preserveStructure: preserveStructure,
                                                         progress: progress) {
                    diagnostics?("\(label) bytes=\(bytes) B validation=failed discarded: \(failure)")
                    return bytes
                }
                try retain(bytes, type, from: file)
                winner = label
                diagnostics?("\(label) bytes=\(bytes) B validation=passed retained: \(bytes <= limit ? "fits" : "over target; continue")")
                return bytes
            }

            let options: [(String, [PDFDocumentWriteOption: Any])] = [
                ("screen", [.optimizeImagesForScreenOption: true]),
                ("jpeg", [.saveImagesAsJPEGOption: true]),
                ("screen+jpeg", [.optimizeImagesForScreenOption: true, .saveImagesAsJPEGOption: true])
            ]
            if hasText || pages <= 500 {
                for (name, option) in options {
                    try Task.checkCancellation()
                    progress(.optimizing)
                    let label = "PDFKit \(name) (JPEG quality/DPI controlled by PDFKit)"
                    let written = try autoreleasepool {
                        guard let fresh = PDFDocument(url: source) else { throw Issue.invalidPDF }
                        return fresh.write(to: candidate, withOptions: option)
                    }
                    if written {
                        try consider(candidate, as: label, type: outputType)
                    } else {
                        diagnostics?("\(label) bytes=unavailable validation=skipped discarded: PDFKit write failed")
                        let space = try? output.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityKey])
                        if let available = space?.volumeAvailableCapacity, available < min(limit, originalBytes) { throw Issue.noSpace }
                    }
                    try? files.removeItem(at: candidate)
                    if Limit.fits(smallest, within: limit) { break }
                }
            }

            if hasText, !scannedPages.isEmpty, !Limit.fits(smallest, within: limit) {
                let recovered = try compressScanPages(in: document, base: published ? output : source,
                                                      indices: scannedPages, to: candidate, limit: limit,
                                                      diagnostics: diagnostics, progress: progress)
                if recovered != nil {
                    try consider(candidate, as: "scan pages + text pages", type: .text)
                } else {
                    diagnostics?("scan pages + text pages bytes=unavailable validation=skipped discarded: PDFKit assembly failed")
                }
                try? files.removeItem(at: candidate)
            }

            func tryTextPasses(_ imagePages: [Int]) throws {
                let rebuilt = Set(imagePages)
                let complete = imagePages.count == pages
                let direct = complete && !hasAnnotations && allowsDirectRebuild(document)
                let base = published && !complete ? output : source
                let stage = candidate.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".pdf")
                diagnostics?("text rebuild pages=\(imagePages.count)/\(pages) direct=\(direct) assemblyBase=\(base == source ? "source" : winner)")
                var pressure = 1.0
                for pass in 1...maximumRasterPasses {
                    try Task.checkCancellation()
                    defer {
                        try? files.removeItem(at: stage)
                        try? files.removeItem(at: candidate)
                    }
                    let label = "text rebuild pass \(pass)"
                    let stageBytes = try renderTextPages(in: document, indices: imagePages, to: stage, limit: limit,
                                                         pressure: pressure, pass: pass, diagnostics: diagnostics,
                                                         progress: progress)
                    var actual = stageBytes
                    if direct {
                        try consider(stage, as: "\(label) direct", type: .text, rebuilt: rebuilt, preserveStructure: true)
                    } else {
                        diagnostics?("\(label) stage bytes=\(stageBytes) B; assemble to retain document structure")
                    }
                    if winner != "\(label) direct" {
                        let written = try replacePages(in: base, count: pages, indices: imagePages, with: stage,
                                                       to: candidate, preservePageBoxes: true, progress: progress)
                        if written != nil {
                            actual = try consider(candidate, as: "\(label) assembled", type: .text, rebuilt: rebuilt) ?? stageBytes
                        } else {
                            diagnostics?("\(label) assembled bytes=unavailable validation=skipped discarded: PDFKit assembly failed")
                        }
                    }
                    if Limit.fits(smallest, within: limit) { break }
                    pressure *= min(0.64, retryFactor(actual: actual, limit: limit))
                }
            }

            if hasText, !Limit.fits(smallest, within: limit) {
                let imagePages = try largeImagePages(in: document)
                diagnostics?("large image detection matched pages: \(imagePages.map { $0 + 1 })")
                if !imagePages.isEmpty { try tryTextPasses(imagePages) }
            }

            if !Limit.fits(smallest, within: limit), !hasText || allowRasterization {
                var pressure = 1.0
                for pass in 1...maximumRasterPasses {
                    defer { try? files.removeItem(at: candidate) }
                    let label = "raster pass \(pass)"
                    let written = try render(document, to: candidate, limit: limit, pressure: pressure,
                                             diagnostics: diagnostics, label: label) { page in
                        progress(.rendering(page, pages, pass))
                    }
                    let bytes = try consider(candidate, as: label, type: hasText ? .raster : .scan,
                                             preserveText: false) ?? written
                    if Limit.fits(smallest, within: limit) { break }
                    pressure *= retryFactor(actual: bytes, limit: limit)
                }
            }
        }

        if !published, case .quality = mode {
            try Task.checkCancellation()
            return PDFCompression(inputBytes: originalBytes, outputBytes: originalBytes, pageCount: pages,
                                  mode: mode, content: outputType, unchanged: true)
        }
        if !published {
            try files.copyItem(at: source, to: output)
            published = true
        }
        try Task.checkCancellation()
        let measured = try PDFImport.size(output)
        guard measured == smallest, measured > 0 else { throw Issue.writeFailed }
        if case .targetBytes(let limit) = mode {
            diagnostics?("final winner=\(winner) bytes=\(measured) B target=\(limit) B fits=\(measured <= limit)")
        }
        completed = true
        return PDFCompression(inputBytes: originalBytes, outputBytes: measured, pageCount: pages,
                              mode: mode, content: outputType, unchanged: measured == originalBytes)
    }

    private static func verify(_ url: URL, against source: PDFDocument, preserveText: Bool, rebuiltPages: Set<Int> = [],
                               preserveStructure: Bool = false,
                               progress: (PDFProgress) -> Void) throws -> Bool {
        try verificationFailure(url, against: source, preserveText: preserveText, rebuiltPages: rebuiltPages,
                                preserveStructure: preserveStructure, progress: progress) == nil
    }

    private static func verificationFailure(_ url: URL, against source: PDFDocument, preserveText: Bool,
                                            rebuiltPages: Set<Int>, preserveStructure: Bool,
                                            progress: (PDFProgress) -> Void) throws -> String? {
        guard let result = PDFDocument(url: url), !result.isLocked else { return "cannot open PDF" }
        guard result.pageCount == source.pageCount else { return "page count \(result.pageCount) vs \(source.pageCount)" }
        if preserveStructure {
            guard try outlinesMatch(source, result) else { return "outlines differ" }
        }
        for index in 0..<source.pageCount {
            try Task.checkCancellation()
            progress(.verifying(index + 1, source.pageCount))
            let failure: String? = autoreleasepool {
                guard let a = source.page(at: index), let b = result.page(at: index),
                      let original = a.pageRef, let copy = b.pageRef else { return "missing page reference" }
                let boxes: [CGPDFBox] = preserveStructure ? [.mediaBox, .cropBox, .bleedBox, .trimBox, .artBox] : [.mediaBox, .cropBox]
                let geometry = a.rotation == b.rotation && boxes.allSatisfy { box in
                    matchingBounds(original.getBoxRect(box), copy.getBoxRect(box))
                }
                guard geometry else { return "page boxes or rotation differ" }
                guard !(preserveText || preserveStructure) || a.label == b.label else { return "page label differs" }
                if preserveText {
                    let originalText = a.string ?? "", copiedText = b.string ?? ""
                    if rebuiltPages.contains(index) {
                        guard originalText.split(whereSeparator: \.isWhitespace) == copiedText.split(whereSeparator: \.isWhitespace)
                        else { return "rebuilt text differs (original \(originalText.count) characters, candidate \(copiedText.count))" }
                    } else if originalText != copiedText {
                        return "text differs"
                    }
                } else if b.numberOfCharacters != 0 {
                    return "raster page unexpectedly contains text"
                }
                if preserveStructure || !rebuiltPages.isEmpty {
                    guard annotationsMatch(a, b, source: source, result: result, exactLinks: preserveStructure)
                    else { return "annotations or links differ" }
                }
                return visuallyMatches(original, copy) ? nil : "visual check failed"
            }
            if let failure { return "page \(index + 1): \(failure)" }
        }
        return nil
    }

    private static func allowsDirectRebuild(_ document: PDFDocument) -> Bool {
        guard let catalog = document.documentRef?.catalog else { return false }
        let keys = ["Outlines", "Metadata", "Names", "Dests", "StructTreeRoot", "OCProperties", "OpenAction",
                    "AA", "ViewerPreferences", "OutputIntents", "Collection", "PageMode", "PageLayout", "Lang", "Threads"]
        return !keys.contains { key in
            var object: CGPDFObjectRef?
            return CGPDFDictionaryGetObject(catalog, key, &object)
        }
    }

    private static func pdfContextInfo(from document: PDFDocument) -> CFDictionary? {
        guard let attributes = document.documentAttributes else { return nil }
        let keys: [(PDFDocumentAttribute, String)] = [
            (.titleAttribute, kCGPDFContextTitle as String),
            (.authorAttribute, kCGPDFContextAuthor as String),
            (.subjectAttribute, kCGPDFContextSubject as String),
            (.keywordsAttribute, kCGPDFContextKeywords as String),
            (.creatorAttribute, kCGPDFContextCreator as String)
        ]
        var info: [String: Any] = [:]
        for (attribute, key) in keys {
            info[key] = attributes[attribute]
        }
        return info as CFDictionary
    }

    private static func largeImagePages(in document: PDFDocument) throws -> [Int] {
        guard let search = LargeImageSearch() else { return [] }
        return try (0..<document.pageCount).filter { index in
            try Task.checkCancellation()
            return autoreleasepool {
                guard let reference = document.page(at: index)?.pageRef else { return false }
                return search.containsLargeImage(in: reference)
            }
        }
    }

    private static func matchingBounds(_ a: CGRect, _ b: CGRect) -> Bool {
        zip([a.minX, a.minY, a.width, a.height], [b.minX, b.minY, b.width, b.height])
            .allSatisfy { abs($0.0 - $0.1) < 0.001 }
    }

    private static func annotationsMatch(_ original: PDFPage, _ copy: PDFPage, source: PDFDocument,
                                         result: PDFDocument, exactLinks: Bool) -> Bool {
        let originals = original.annotations, copies = copy.annotations
        guard originals.count == copies.count else { return false }
        return zip(originals, copies).allSatisfy { a, b in
            guard a.type == b.type, a.shouldDisplay == b.shouldDisplay, matchingBounds(a.bounds, b.bounds),
                  (a.action as? PDFActionURL)?.url == (b.action as? PDFActionURL)?.url else { return false }
            let aTarget = (a.action as? PDFActionGoTo)?.destination ?? a.destination
            let bTarget = (b.action as? PDFActionGoTo)?.destination ?? b.destination
            if exactLinks, aTarget?.point != bTarget?.point || aTarget?.zoom != bTarget?.zoom { return false }
            return aTarget?.page.map { source.index(for: $0) } == bTarget?.page.map { result.index(for: $0) }
        }
    }

    private static func outlinesMatch(_ source: PDFDocument, _ result: PDFDocument) throws -> Bool {
        var pending: [(PDFOutline?, PDFOutline?)] = [(source.outlineRoot, result.outlineRoot)]
        while let (original, copy) = pending.popLast() {
            try Task.checkCancellation()
            guard let original, let copy else {
                if original == nil, copy == nil { continue }
                return false
            }
            guard original.label == copy.label, original.numberOfChildren == copy.numberOfChildren,
                  (original.action as? PDFActionURL)?.url == (copy.action as? PDFActionURL)?.url else { return false }
            let a = (original.action as? PDFActionGoTo)?.destination ?? original.destination
            let b = (copy.action as? PDFActionGoTo)?.destination ?? copy.destination
            guard a?.page.map({ source.index(for: $0) }) == b?.page.map({ result.index(for: $0) }),
                  a?.point == b?.point, a?.zoom == b?.zoom else { return false }
            for index in 0..<original.numberOfChildren {
                pending.append((original.child(at: index), copy.child(at: index)))
            }
        }
        return true
    }

    private static func renderQualityImages(_ document: PDFDocument, source: URL, to candidate: URL,
                                            indices: [Int], budget: PageBudget, preserveText: Bool,
                                            progress: (PDFProgress) -> Void) throws {
        let stage = candidate.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: stage) }
        _ = try render(document, to: stage, limit: 0, pressure: 1, indices: indices, fixedBudget: budget) { page in
            progress(.rendering(page, indices.count, 1))
        }
        if indices.count == document.pageCount,
           try verify(stage, against: document, preserveText: preserveText, preserveStructure: true, progress: progress) {
            try FileManager.default.moveItem(at: stage, to: candidate)
        } else {
            _ = try replacePages(in: source, count: document.pageCount, indices: indices, with: stage,
                                 to: candidate, preservePageBoxes: true, progress: progress)
        }
    }

    private static func compressScanPages(in original: PDFDocument, base: URL, indices: [Int], to candidate: URL,
                                          limit: Int, diagnostics: ((String) -> Void)?,
                                          progress: (PDFProgress) -> Void) throws -> Int? {
        let images = candidate.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: images) }
        let otherPages = original.pageCount - indices.count
        let budget = max(limit / 4, limit - otherPages * 3_000)
        _ = try render(original, to: images, limit: budget, pressure: 0.86, indices: indices,
                       diagnostics: diagnostics, label: "scan pages + text pages") { page in
            progress(.rendering(page, indices.count, 1))
        }
        return try replacePages(in: base, count: original.pageCount, indices: indices,
                                with: images, to: candidate, progress: progress)
    }

    private static func replacePages(in base: URL, count: Int, indices: [Int], with pages: URL,
                                     to candidate: URL, preservePageBoxes: Bool = false,
                                     progress: (PDFProgress) -> Void) throws -> Int? {
        return try autoreleasepool {
            guard let rebuilt = PDFDocument(url: pages), rebuilt.pageCount == indices.count,
                  let mixed = PDFDocument(url: base), mixed.pageCount == count else { return nil }
            var replacements: [Int: PDFPage] = [:]
            for (slot, index) in indices.enumerated() {
                try Task.checkCancellation()
                guard let replacement = rebuilt.page(at: slot)?.copy() as? PDFPage else { return nil }
                replacements[index] = replacement
            }

            let restoreLinks = try linkUpdates(in: mixed, replacements: replacements)
            for index in indices {
                try Task.checkCancellation()
                guard let old = mixed.page(at: index), let replacement = replacements[index] else { return nil }
                replacement.rotation = old.rotation
                if preservePageBoxes {
                    for box in [PDFDisplayBox.bleedBox, .trimBox, .artBox] {
                        if !matchingBounds(old.bounds(for: box), replacement.bounds(for: box)) {
                            replacement.setBounds(old.bounds(for: box), for: box)
                        }
                    }
                }
                for annotation in old.annotations {
                    old.removeAnnotation(annotation)
                    replacement.addAnnotation(annotation)
                }
                mixed.removePage(at: index)
                mixed.insert(replacement, at: index)
            }
            for restore in restoreLinks { restore() }
            try Task.checkCancellation()
            progress(.optimizing)
            let written = withExtendedLifetime(rebuilt) { mixed.write(to: candidate) }
            try Task.checkCancellation()
            guard written else { return nil }
            return try PDFImport.size(candidate)
        }
    }

    private static func linkUpdates(in document: PDFDocument, replacements: [Int: PDFPage]) throws -> [() -> Void] {
        func redirected(_ destination: PDFDestination?) -> PDFDestination? {
            guard let destination, let old = destination.page,
                  let page = replacements[document.index(for: old)] else { return nil }
            let target = PDFDestination(page: page, at: destination.point)
            target.zoom = destination.zoom
            return target
        }

        var updates: [() -> Void] = []
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            for annotation in document.page(at: index)?.annotations ?? [] {
                if let action = annotation.action as? PDFActionGoTo, let target = redirected(action.destination) {
                    updates.append { annotation.action = PDFActionGoTo(destination: target) }
                } else if let target = redirected(annotation.destination) {
                    updates.append { annotation.destination = target }
                }
            }
        }
        var outlines = document.outlineRoot.map { [$0] } ?? []
        while let outline = outlines.popLast() {
            try Task.checkCancellation()
            if let action = outline.action as? PDFActionGoTo, let target = redirected(action.destination) {
                updates.append { outline.action = PDFActionGoTo(destination: target) }
            } else if let target = redirected(outline.destination) {
                updates.append { outline.destination = target }
            }
            outlines.append(contentsOf: (0..<outline.numberOfChildren).compactMap { outline.child(at: $0) })
        }
        return updates
    }

    private static func visuallyMatches(_ original: CGPDFPage, _ copy: CGPDFPage) -> Bool {
        let side = 20
        func sample(_ page: CGPDFPage) -> [UInt8]? {
            var values = [UInt8](repeating: 255, count: side * side)
            let valid = values.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) -> Bool in
                guard let canvas = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                             bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                             bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                let rect = CGRect(x: 0, y: 0, width: CGFloat(side), height: CGFloat(side))
                canvas.interpolationQuality = .medium
                canvas.concatenate(page.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
                canvas.clip(to: page.getBoxRect(.cropBox))
                canvas.drawPDFPage(page)
                return true
            }
            return valid ? values : nil
        }
        guard let a = sample(original), let b = sample(copy) else { return false }
        let difference = zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return difference <= side * side * 30
    }

    private static func render(_ document: PDFDocument, to url: URL, limit: Int, pressure: Double, indices: [Int]? = nil,
                               fixedBudget: PageBudget? = nil,
                                diagnostics: ((String) -> Void)? = nil, label: String = "raster",
                               onPage: (Int) -> Void) throws -> Int {
        let pages = indices ?? Array(0..<document.pageCount)
        let writer = try ImagePDFWriter(url: url, pages: pages.count)
        for (slot, index) in pages.enumerated() {
            try Task.checkCancellation()
            onPage(slot + 1)
            let budget = try fixedBudget ?? pageBudget(limit: limit, used: writer.byteCount, count: pages.count,
                                                       slot: slot, pressure: pressure)
            try autoreleasepool {
                guard let page = document.page(at: index), let reference = page.pageRef else { throw Issue.invalidPDF }
                let raster = try rasterize(reference, box: fixedBudget == nil ? .cropBox : .mediaBox, budget: budget,
                                           annotations: fixedBudget == nil ? page.annotations : [])
                diagnostics?(rasterDescription(label, page: index + 1, budget: budget, raster: raster))
                try writer.add(raster.jpeg, pixelsWide: raster.width, pixelsHigh: raster.height,
                               page: reference, inverse: raster.inverse, preservePageBoxes: fixedBudget != nil)
            }
        }
        try Task.checkCancellation()
        return try writer.finish()
    }

    private static func renderTextPages(in original: PDFDocument, indices: [Int], to stage: URL,
                                        limit: Int, pressure: Double, pass: Int,
                                        fixedBudget: PageBudget? = nil,
                                        diagnostics: ((String) -> Void)? = nil,
                                        progress: (PDFProgress) -> Void) throws -> Int {
        do {
            guard let pdf = CGContext(stage as CFURL, mediaBox: nil, pdfContextInfo(from: original))
            else { throw Issue.writeFailed }
            defer { pdf.closePDF() }
            var used = 512
            let ceiling = allocation(quality: .balanced)
            for (slot, index) in indices.enumerated() {
                try Task.checkCancellation()
                progress(.rendering(slot + 1, indices.count, pass))
                let budget: PageBudget
                if let fixedBudget {
                    budget = fixedBudget
                } else {
                    let unscaled = pageBudget(limit: limit, used: used, count: indices.count, slot: slot, pressure: 1)
                    budget = PageBudget(quality: max(0.08, min(ceiling.quality, unscaled.quality) * pressure),
                                        dpi: max(48, min(ceiling.dpi, unscaled.dpi) * sqrt(pressure)))
                }
                used += try autoreleasepool {
                    guard let page = original.page(at: index), let reference = page.pageRef else { throw Issue.invalidPDF }
                    let raster = try rasterize(reference, box: .mediaBox, budget: budget)
                    diagnostics?(rasterDescription("text rebuild pass \(pass)", page: index + 1,
                                                   budget: budget, raster: raster))
                    guard let provider = CGDataProvider(data: raster.jpeg as CFData),
                          let image = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true,
                                              intent: .defaultIntent) else { throw Issue.writeFailed }
                    let boxes = [kCGPDFContextMediaBox as String: pdfBox(reference.getBoxRect(.mediaBox)),
                                 kCGPDFContextCropBox as String: pdfBox(reference.getBoxRect(.cropBox))]
                    pdf.beginPDFPage(boxes as CFDictionary)
                    defer { pdf.endPDFPage() }
                    pdf.saveGState()
                    pdf.concatenate(raster.inverse)
                    pdf.draw(image, in: CGRect(x: 0, y: 0, width: raster.width, height: raster.height))
                    pdf.restoreGState()
                    try drawTextLayer(of: page, in: pdf)
                    return raster.jpeg.count + 512
                }
            }
        }
        return try PDFImport.size(stage)
    }

    private struct RasterPage {
        let jpeg: Data
        let width: Int
        let height: Int
        let inverse: CGAffineTransform
    }

    private static func rasterDescription(_ label: String, page: Int, budget: PageBudget, raster: RasterPage) -> String {
        let scale = hypot(raster.inverse.a, raster.inverse.b)
        return "\(label) page=\(page) JPEG quality=\(String(format: "%.3f", budget.quality)) "
            + "DPI=\(String(format: "%.1f", 72 / Double(scale))) (requested \(String(format: "%.1f", budget.dpi))) "
            + "pixels=\(raster.width)x\(raster.height) JPEG bytes=\(raster.jpeg.count)"
    }

    private static func pdfBox(_ box: CGRect) -> Data {
        withUnsafeBytes(of: box) { Data($0) }
    }

    private static func drawTextLayer(of page: PDFPage, in context: CGContext) throws {
        guard let lines = page.selection(for: page.bounds(for: .mediaBox))?.selectionsByLine() else { return }
        let fontKey = NSAttributedString.Key(kCTFontAttributeName as String)
        for selection in lines {
            try Task.checkCancellation()
            let bounds = selection.bounds(for: page)
            guard let text = selection.string?.trimmingCharacters(in: .newlines), !text.isEmpty,
                  bounds.minX.isFinite, bounds.minY.isFinite, bounds.width.isFinite, bounds.height.isFinite,
                  !bounds.isEmpty, let font = CTFontCreateUIFontForLanguage(.system, bounds.height * 0.82, nil)
            else { continue }
            let attributedText = NSAttributedString(string: text, attributes: [fontKey: font])
            let line = CTLineCreateWithAttributedString(attributedText as CFAttributedString)
            var descent: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, &descent, nil) - CTLineGetTrailingWhitespaceWidth(line))
            guard width > 0 else { continue }
            context.saveGState()
            context.setTextDrawingMode(.invisible)
            context.textMatrix = CGAffineTransform(scaleX: bounds.width / width, y: 1)
            context.textPosition = CGPoint(x: bounds.minX, y: bounds.minY + descent)
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    private static func pageBudget(limit: Int, used: Int, count: Int, slot: Int, pressure: Double) -> PageBudget {
        let overhead = 512 * count + 512
        let remaining = count - slot
        return allocation(bytes: max((limit - overhead) / 4, limit - used - 512 * remaining),
                          remaining: remaining, pressure: pressure)
    }

    private static func rasterize(_ reference: CGPDFPage, box displayBox: CGPDFBox, budget: PageBudget,
                                   annotations: [PDFAnnotation] = []) throws -> RasterPage {
        let box = reference.getBoxRect(displayBox)
        let turned = reference.rotationAngle % 180 != 0
        let width = turned ? box.height : box.width, height = turned ? box.width : box.height
        let scale = min(budget.dpi / 72, maxSide / max(width, height), sqrt(maxPixels / (width * height)))
        guard width.isFinite, height.isFinite, scale.isFinite, scale > 0 else { throw Issue.invalidPDF }
        let w = max(1, Int((width * scale).rounded(.down))), h = max(1, Int((height * scale).rounded(.down)))
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw Issue.tooLarge
        }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(rect)
        let transform = reference.getDrawingTransform(displayBox, rect: rect, rotate: 0, preserveAspectRatio: true)
        context.concatenate(transform)
        context.clip(to: box)
        context.drawPDFPage(reference)
        context.translateBy(x: box.minX, y: box.minY)
        for annotation in annotations where annotation.shouldDisplay {
            context.saveGState()
            annotation.draw(with: .cropBox, in: context)
            context.restoreGState()
        }
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let jpeg = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Issue.writeFailed }
        CGImageDestinationAddImage(jpeg, image, [kCGImageDestinationLossyCompressionQuality: budget.quality] as CFDictionary)
        guard CGImageDestinationFinalize(jpeg) else { throw Issue.writeFailed }
        return RasterPage(jpeg: data as Data, width: w, height: h, inverse: transform.inverted())
    }
}
