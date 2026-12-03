import PDFKit
import XCTest

final class PDFURLImportTests: XCTestCase {
    func testOnlyHTTPSIsAcceptedForInputAndRedirects() throws {
        let https = try XCTUnwrap(PDFURLImport.httpsURL("  https://example.test/file.pdf  "))
        let request = URLRequest(url: https)
        XCTAssertEqual(PDFURLImport.redirect(request), request)
        for invalid in ["http://example.test/a.pdf", "file:///tmp/a.pdf", "https://", "https://user@example.test/a"] {
            XCTAssertNil(PDFURLImport.httpsURL(invalid))
        }
        let downgrade = URLRequest(url: try XCTUnwrap(URL(string: "http://example.test/file.pdf")))
        XCTAssertNil(PDFURLImport.redirect(downgrade))
    }

    func testStreamedPDFMatchesFileImportAndReportsProgress() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let updates = AsyncStream<PDFURLImport.Progress>.makeStream()
        let download = try await PDFURLImport.fetch(link("valid"), into: root, configuration: configuration()) {
            updates.continuation.yield($0)
        }
        updates.continuation.finish()
        XCTAssertEqual(download.lastPathComponent, "Statement.pdf")
        XCTAssertEqual(try Data(contentsOf: download), LinkFixtureProtocol.samplePDF)
        var counts: [Int] = []
        for await progress in updates.stream { counts.append(progress.received) }
        XCTAssertEqual(counts.first, 0)
        XCTAssertEqual(counts.last, LinkFixtureProtocol.samplePDF.count)
        XCTAssertEqual(counts, counts.sorted())

        let local = root.appendingPathComponent("local.pdf")
        try LinkFixtureProtocol.samplePDF.write(to: local)
        let fromFile = root.appendingPathComponent("from-file.pdf")
        let fromNetwork = root.appendingPathComponent("from-network.pdf")
        try PDFImport.copy(local, to: fromFile)
        try PDFImport.copy(download, to: fromNetwork)
        try FileManager.default.removeItem(at: download.deletingLastPathComponent())
        let localResult = root.appendingPathComponent("file-result.pdf")
        let linkResult = root.appendingPathComponent("link-result.pdf")
        let a = try PDFCompressor.compress(fromFile, to: localResult, mode: .standard)
        let b = try PDFCompressor.compress(fromNetwork, to: linkResult, mode: .standard)
        XCTAssertEqual(a.outputBytes, b.outputBytes)
        XCTAssertEqual(try Data(contentsOf: localResult), try Data(contentsOf: linkResult))

        let noCopy = root.appendingPathComponent("optimized-result.pdf")
        let quality = try PDFCompressor.compress(fromNetwork, to: noCopy, mode: .quality(.compact))
        XCTAssertTrue(quality.unchanged)
        XCTAssertFalse(quality.canExport)
        XCTAssertEqual(quality.inputBytes, quality.outputBytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: noCopy.path))
    }

    func testFailuresLeaveNoDownloadFiles() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let scenarios: [(String, Int, Issue)] = [
            ("network", 1_000, .linkNetwork), ("interrupted", 1_000, .linkInterrupted),
            ("missing", 1_000, .linkHTTP), ("login", 1_000, .linkWebPage),
            ("html", 1_000, .linkWebPage), ("disguised", 1_000, .linkWebPage),
            ("invalid", 1_000, .invalidPDF), ("declared-large", 64, .tooLarge),
            ("streamed-large", 64, .tooLarge)
        ]
        for (path, size, expected) in scenarios {
            do {
                _ = try await PDFURLImport.fetch(link(path), into: root, configuration: configuration(), byteLimit: size)
                XCTFail("Unexpected success for \(path)")
            } catch {
                XCTAssertEqual(error as? Issue, expected, path)
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [], path)
        }
    }

    func testStreamRejectsDisguisedHTMLBeforeWritingFirstKilobyte() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let updates = AsyncStream<PDFURLImport.Progress>.makeStream()
        do {
            _ = try await PDFURLImport.fetch(link("large-html"), into: root, configuration: configuration()) {
                updates.continuation.yield($0)
            }
            XCTFail("Unexpected download of an HTML page")
        } catch {
            XCTAssertEqual(error as? Issue, .linkWebPage)
        }
        updates.continuation.finish()
        var counts: [Int] = []
        for await progress in updates.stream { counts.append(progress.received) }
        XCTAssertEqual(counts, [0])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    func testLongPDFWithGenericMIMEIsImportedAtTheExactByteLimit() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let expected = LinkFixtureProtocol.longPDF
        let download = try await PDFURLImport.fetch(link("long-pdf"), into: root,
                                                   configuration: configuration(), byteLimit: expected.count)
        XCTAssertEqual(download.lastPathComponent, "long-pdf.pdf")
        XCTAssertEqual(try Data(contentsOf: download), expected)
    }

    func testCancellationDiscardsPartialDownload() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let updates = AsyncStream<PDFURLImport.Progress>.makeStream()
        let url = try link("waiting")
        let config = configuration()
        let task = Task {
            defer { updates.continuation.finish() }
            return try await PDFURLImport.fetch(url, into: root, configuration: config) {
                updates.continuation.yield($0)
            }
        }
        var readSomeBytes = false
        for await progress in updates.stream where progress.received > 0 {
            readSomeBytes = true
            task.cancel()
            break
        }
        XCTAssertTrue(readSomeBytes)
        let result = await task.result
        switch result {
        case .failure(let error): XCTAssertEqual(error as? Issue, .cancelled)
        case .success: XCTFail("Cancelled transfer returned a staged PDF")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    private func link(_ path: String) throws -> URL {
        try XCTUnwrap(URL(string: "https://example.test/" + path))
    }

    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LinkFixtureProtocol.self]
        return config
    }
}

private final class LinkFixtureProtocol: URLProtocol {
    static let samplePDF = makePDF()
    static let longPDF = makePDF(trailerPadding: 2048)

    private static func makePDF(trailerPadding: Int = 0) -> Data {
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] >>"
        ]
        var pdf = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xref = pdf.utf8.count
        pdf += "xref\n0 4\n0000000000 65535 f \n"
        for offset in offsets { pdf += String(format: "%010d 00000 n \n", offset) }
        pdf += "trailer\n<< /Root 1 0 R /Size 4 >>\n"
        pdf += String(repeating: "\n", count: trailerPadding)
        pdf += "startxref\n\(xref)\n%%EOF\n"
        return Data(pdf.utf8)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let path = url.lastPathComponent
        if path == "network" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let status = path == "missing" ? 404 : (path == "login" ? 401 : 200)
        var headers = ["Content-Type": "application/pdf"]
        switch path {
        case "html": headers["Content-Type"] = "text/html"
        case "declared-large": headers["Content-Length"] = "250"
        case "valid": headers["Content-Disposition"] = "attachment; filename=\"Statement.pdf\""
        case "long-pdf":
            headers["Content-Type"] = "application/octet-stream"
            headers["Content-Length"] = String(Self.longPDF.count)
        default: break
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        switch path {
        case "interrupted":
            client?.urlProtocol(self, didLoad: Data(Self.samplePDF.prefix(20)))
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        case "waiting":
            client?.urlProtocol(self, didLoad: Data(Self.samplePDF.prefix(20)))
            return
        case "disguised", "html":
            client?.urlProtocol(self, didLoad: Data("<!doctype html><html>Sign in</html>".utf8))
        case "large-html":
            client?.urlProtocol(self, didLoad: Data(("<!doctype html><html>" + String(repeating: " ", count: 2048)).utf8))
            client?.urlProtocol(self, didLoad: Data("</html>".utf8))
        case "long-pdf":
            client?.urlProtocol(self, didLoad: Data(Self.longPDF.prefix(2)))
            client?.urlProtocol(self, didLoad: Data(Self.longPDF.dropFirst(2)))
        case "invalid":
            client?.urlProtocol(self, didLoad: Data("An ordinary text file".utf8))
        case "declared-large":
            break
        default:
            let mid = Self.samplePDF.count / 2
            client?.urlProtocol(self, didLoad: Data(Self.samplePDF.prefix(mid)))
            client?.urlProtocol(self, didLoad: Data(Self.samplePDF.dropFirst(mid)))
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
