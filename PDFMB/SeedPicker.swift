import SwiftUI

struct SeedPicker: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 12) {
            Text(L.t("home.choose")).font(.title2.bold())
            ActionButton(title: "Application.pdf", icon: "doc", id: "seed-single") { start(batch: false) }
            ActionButton(title: "2 PDFs", icon: "doc.on.doc", id: "seed-batch") { start(batch: true) }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-core-ui") {
                ActionButton(title: "3 PDFs", icon: "doc.on.doc", id: "seed-core-batch") { self.start(batch: true, core: true) }
            }
            #endif
            ActionButton(title: L.t("common.cancel"), icon: "xmark", id: "seed-cancel", secondary: true) {
                model.screen = .home
            }
        }.padding(16).surface(Color.white)
    }

    private func start(batch: Bool, core: Bool = false) {
        guard let workspace = model.workspace else { return }
        let fixtures = workspace.root.appendingPathComponent("Fixtures", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: fixtures, withIntermediateDirectories: true)
            let a = fixtures.appendingPathComponent("Application.pdf")
            if !FileManager.default.fileExists(atPath: a.path) { try fixture(at: a, pages: 3, photo: true) }
            var urls = [a]
            #if DEBUG
            if core {
                let optimized = fixtures.appendingPathComponent("Optimized.pdf")
                let invalid = fixtures.appendingPathComponent("Unreadable.pdf")
                try SeedPDFLinkProtocol.samplePDF.write(to: optimized, options: .atomic)
                try Data("Invalid PDF sample".utf8).write(to: invalid, options: .atomic)
                urls += [optimized, invalid]
            } else if batch {
                urls.append(try batchFixture(in: fixtures))
            }
            #else
            if batch { urls.append(try batchFixture(in: fixtures)) }
            #endif
            model.start(urls)
        } catch { model.issue = Issue.from(error) }
    }

    private func batchFixture(in fixtures: URL) throws -> URL {
        let screenshots = ProcessInfo.processInfo.arguments.contains("-store-shots")
        let b = fixtures.appendingPathComponent(screenshots ? "Unreadable.pdf" : "Checklist.pdf")
        if screenshots {
            try Data("Invalid PDF sample".utf8).write(to: b, options: .atomic)
        } else if !FileManager.default.fileExists(atPath: b.path) {
            try fixture(at: b, pages: 2, photo: false)
        }
        return b
    }

    private func fixture(at url: URL, pages: Int, photo: Bool) throws {
        let paper = CGRect(x: 0, y: 0, width: 430, height: 570)
        let pictures = photo ? (0..<pages).compactMap { seedImage($0) } : []
        try UIGraphicsPDFRenderer(bounds: paper).writePDF(to: url) { context in
            for index in 0..<pages {
                context.beginPage()
                let title = "Application checklist · \(index + 1)"
                (title as NSString).draw(at: CGPoint(x: 24, y: 24), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 20)])
                for (line, text) in ["Identification and contact details", "Supporting documents",
                                     "Signed declaration and application date"].enumerated() {
                    (text as NSString).draw(at: CGPoint(x: 24, y: CGFloat(61 + line * 19)),
                                            withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
                }
                if pictures.indices.contains(index) {
                    pictures[index].draw(in: CGRect(x: 24, y: 130, width: 382, height: 410))
                }
            }
        }
    }

    private func seedImage(_ salt: Int) -> UIImage? {
        let width = 1_700, height = 1_850
        var number = UInt64(271_828 + salt * 1_171)
        var rgb = Data(count: width * height * 3)
        rgb.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            for y in 0..<height {
                for x in 0..<width {
                    number = number &* 2_862_933_555_777_941_757 &+ 3_037_000_493
                    let offset = 3 * (y * width + x)
                    let jitter = Int((number >> 54) & 63)
                    let sky = y < height / 3 ? 35 : 5
                    let hill = ((x / 20) + (y / 11) + salt * 7) % 61
                    bytes[offset] = UInt8(100 + hill + jitter)
                    bytes[offset + 1] = UInt8(117 + hill + jitter / 2)
                    bytes[offset + 2] = UInt8(105 + sky + jitter)
                }
            }
        }
        guard let provider = CGDataProvider(data: rgb as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 24,
                                  bytesPerRow: width * 3, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: image)
    }
}

#if DEBUG
final class SeedPDFLinkProtocol: URLProtocol {
    static let samplePDF: Data = {
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] /Contents 4 0 R >>",
            "<< /Length 23 >>\nstream\n0.8 g 20 20 50 60 re f\nendstream"
        ]
        var pdf = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xref = pdf.utf8.count
        pdf += "xref\n0 5\n0000000000 65535 f \n"
        for offset in offsets { pdf += String(format: "%010d 00000 n \n", offset) }
        pdf += "trailer\n<< /Root 1 0 R /Size 5 >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(pdf.utf8)
    }()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let html = url.path == "/preview"
        let body = html ? Data("<html>Sign in</html>".utf8) : Self.samplePDF
        let headers = ["Content-Type": html ? "text/html" : "application/pdf",
                       "Content-Length": String(body.count)]
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                             headerFields: headers) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if url.path == "/slow.pdf" { return }
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
#endif
