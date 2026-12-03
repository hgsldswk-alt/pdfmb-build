import Foundation

enum PDFURLImport {
    struct Progress: Sendable {
        let received: Int
        let expected: Int?
    }

    static func httpsURL(_ input: String) -> URL? {
        let cleaned = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: cleaned), accepts(url) else { return nil }
        return url
    }

    static func accepts(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false
            && url.user == nil && url.password == nil
    }

    static func redirect(_ request: URLRequest) -> URLRequest? {
        guard let url = request.url, accepts(url) else { return nil }
        return request
    }

    static func filename(_ response: HTTPURLResponse) -> String {
        let proposed = response.value(forHTTPHeaderField: "Content-Disposition") == nil
            ? response.url?.lastPathComponent : response.suggestedFilename
        let clean = (proposed ?? "").unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !"/\\:".unicodeScalars.contains($0)
        }
        return PDFImport.outputName(String(String.UnicodeScalarView(clean))
            .trimmingCharacters(in: .whitespacesAndNewlines), compressed: false)
    }

    static func fetch(_ url: URL, into root: URL, configuration: URLSessionConfiguration = .ephemeral,
                      byteLimit: Int = PDFImport.byteLimit,
                      progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws -> URL {
        guard accepts(url) else { throw Issue.linkHTTPS }
        try Task.checkCancellation()
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let completion = AsyncStream<Result<URL, Issue>>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let delegate = Transfer(folder: folder, byteLimit: byteLimit, progress: progress, completion: completion.continuation)
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        configuration.timeoutIntervalForRequest = 30
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: queue)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: url)
        let waiter = Task.detached {
            var iterator = completion.stream.makeAsyncIterator()
            return await iterator.next() ?? .failure(.linkInterrupted)
        }
        let result = await withTaskCancellationHandler {
            task.resume()
            return await waiter.value
        } onCancel: {
            task.cancel()
        }
        if Task.isCancelled {
            try? FileManager.default.removeItem(at: folder)
            throw Issue.cancelled
        }
        return try result.get()
    }

    private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private static let headerLimit = 1024
        private let folder: URL
        private let byteLimit: Int
        private let progress: @Sendable (Progress) -> Void
        private let completion: AsyncStream<Result<URL, Issue>>.Continuation
        private var file: FileHandle?
        private var output: URL?
        private var expected: Int?
        private var received = 0
        private var prefix = Data()
        private var issue: Issue?

        private func validateHeader() throws {
            let header = String(decoding: prefix, as: UTF8.self).lowercased()
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
            if header.hasPrefix("<!doctype html") || header.hasPrefix("<html") || header.hasPrefix("<head") {
                throw Issue.linkWebPage
            }
            guard prefix.range(of: Data("%PDF-".utf8)) != nil else { throw Issue.invalidPDF }
        }

        init(folder: URL, byteLimit: Int, progress: @escaping @Sendable (Progress) -> Void,
             completion: AsyncStream<Result<URL, Issue>>.Continuation) {
            self.folder = folder
            self.byteLimit = byteLimit
            self.progress = progress
            self.completion = completion
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            let allowed = PDFURLImport.redirect(request)
            if allowed == nil { issue = .linkHTTPS }
            completionHandler(allowed)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            do {
                if let issue { throw issue }
                guard let http = response as? HTTPURLResponse else { throw Issue.linkHTTP }
                guard let url = http.url, PDFURLImport.accepts(url) else { throw Issue.linkHTTPS }
                guard (200..<300).contains(http.statusCode), http.statusCode != 206 else {
                    throw [401, 403].contains(http.statusCode) ? Issue.linkWebPage : Issue.linkHTTP
                }
                if ["text/html", "application/xhtml+xml"].contains(http.mimeType?.lowercased() ?? "") {
                    throw Issue.linkWebPage
                }
                let encoding = http.value(forHTTPHeaderField: "Content-Encoding")?.lowercased()
                if encoding == nil || encoding == "identity" {
                    let length = http.expectedContentLength
                    guard length <= Int64(byteLimit) else { throw Issue.tooLarge }
                    if length >= 0 { expected = Int(length) }
                }
                let destination = folder.appendingPathComponent(PDFURLImport.filename(http))
                guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
                    throw Issue.writeFailed
                }
                file = try FileHandle(forWritingTo: destination)
                output = destination
                progress(Progress(received: 0, expected: expected))
                completionHandler(.allow)
            } catch {
                issue = Issue.from(error)
                completionHandler(.cancel)
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard issue == nil, let file else { return }
            do {
                guard data.count <= byteLimit - received else { throw Issue.tooLarge }
                if prefix.count < Self.headerLimit {
                    prefix.append(contentsOf: data.prefix(Self.headerLimit - prefix.count))
                    if prefix.count == Self.headerLimit { try validateHeader() }
                }
                try file.write(contentsOf: data)
                received += data.count
                progress(Progress(received: received, expected: expected))
            } catch {
                issue = Issue.from(error)
                dataTask.cancel()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let result: Result<URL, Issue>
            do {
                defer { try? file?.close() }
                if let issue { throw issue }
                if let error {
                    if (error as? URLError)?.code == .cancelled { throw Issue.cancelled }
                    throw output == nil ? Issue.linkNetwork : Issue.linkInterrupted
                }
                guard let output, let file else { throw Issue.linkHTTP }
                try file.close()
                self.file = nil
                if let expected, received != expected { throw Issue.linkInterrupted }
                if prefix.count < Self.headerLimit { try validateHeader() }
                guard received > 0, try PDFImport.size(output) == received else { throw Issue.invalidPDF }
                _ = try PDFCompressor.open(output)
                result = .success(output)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                result = .failure(Issue.from(error))
            }
            completion.yield(result)
            completion.finish()
        }
    }
}
