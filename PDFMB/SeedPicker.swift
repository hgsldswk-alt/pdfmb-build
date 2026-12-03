import SwiftUI

struct SeedPicker: View {
    private enum Selection: Equatable, Sendable {
        case single, batch, core
    }

    @ObservedObject var model: AppModel
    @State private var selection: Selection?
    private var storeShots: Bool { ProcessInfo.processInfo.arguments.contains("-store-shots") }

    var body: some View {
        VStack(spacing: 12) {
            Text(L.t("home.choose")).font(.title2.bold())
            ActionButton(title: "Application.pdf", icon: "doc", id: "seed-single") { selection = .single }
                .disabled(selection != nil)
            ActionButton(title: storeShots ? "3 PDFs" : "2 PDFs", icon: "doc.on.doc", id: "seed-batch") { selection = .batch }
                .disabled(selection != nil)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-core-ui") {
                ActionButton(title: "3 PDFs", icon: "doc.on.doc", id: "seed-core-batch") { selection = .core }
                    .disabled(selection != nil)
            }
            #endif
            ActionButton(title: L.t("common.cancel"), icon: "xmark", id: "seed-cancel", secondary: true) {
                model.screen = .home
            }
        }
        .padding(16).surface(Color.white)
        .task(id: selection) { [selection] in
            if let selection { await start(selection) }
        }
    }

    private func start(_ requested: Selection) async {
        guard let workspace = model.workspace else { selection = nil; return }
        let folder = workspace.root.appendingPathComponent("Fixtures", isDirectory: true)
        let worker = Task.detached(priority: .userInitiated) { [storeShots] in
            try Self.prepare(requested, in: folder, storeShots: storeShots)
        }
        let result = await withTaskCancellationHandler {
            await worker.result
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled, model.screen == .seedPicker else { return }
        selection = nil
        switch result {
        case .success(let urls): model.start(urls)
        case .failure(let error): model.issue = Issue.from(error)
        }
    }

    private nonisolated static func prepare(_ selection: Selection, in folder: URL, storeShots: Bool) throws -> [URL] {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var suffix: String?
        #if DEBUG
        if selection == .single, let value = ProcessInfo.processInfo.environment["PDFMB_TEST_EXPORT_SUFFIX"] {
            suffix = UUID(uuidString: value)?.uuidString
        }
        #endif
        let application = try SeedPDFSamples.application.write(in: folder, suffix: suffix)
        try Task.checkCancellation()
        switch selection {
        case .single:
            return [application]
        case .batch:
            let samples: [SeedPDFSamples] = storeShots ? [.sitePlan, .fieldNotes] : [.checklist]
            return [application] + (try samples.map { try $0.write(in: folder) })
        case .core:
            #if DEBUG
            let optimized = folder.appendingPathComponent("Optimized.pdf")
            let invalid = folder.appendingPathComponent("Unreadable.pdf")
            try SeedPDFLinkProtocol.samplePDF.write(to: optimized, options: .atomic)
            try Data("Invalid PDF sample".utf8).write(to: invalid, options: .atomic)
            return [application, optimized, invalid]
            #else
            return [application]
            #endif
        }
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
