import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    enum Screen: Hashable {
        case home, working, batch, result(UUID), settings, shareRule, milestone(Int)
        case custom, ruleImport, rulePreview(Int), rasterConsent(UUID), qualityRetry(UUID), seedPicker, pdfLink
    }

    @Published var screen: Screen = .home
    @Published var selectedLimit = Limit.standard
    @Published var byQuality = false
    @Published var selectedQuality: CompressionQuality = .balanced
    @Published var issue: Issue?
    @Published var current: [Entry] = []
    @Published var index = Workspace.Index()
    @Published var progress: PDFProgress = .reading
    @Published var workingName = ""
    @Published var jobMode = CompressionMode.standard
    @Published var position = 0
    @Published var total = 0
    @Published var stopping = false
    @Published var reviewPending = false
    @Published var fromBatch = false
    @Published var downloading = false
    @Published var downloadStopping = false
    @Published var downloadProgress: PDFURLImport.Progress?
    @Published var linkText = ""

    #if DEBUG
    let testing = ProcessInfo.processInfo.arguments.contains("-seed")
    #else
    let testing = false
    #endif
    private(set) var workspace: Workspace?
    private var work: Task<Void, Never>?
    private var worker: Task<[Entry], Never>?
    private var download: Task<URL, Error>?
    private var externalQueue: [URL] = []
    private var systemPanelOpen = false

    var mode: CompressionMode { byQuality ? .quality(selectedQuality) : .targetBytes(selectedLimit) }

    var archiveEntries: [Entry] {
        guard let workspace else { return [] }
        return index.recent.map { entry in
            var result = entry
            result.output = workspace.archivedOutput(for: entry)
            return result
        }.filter { entry in
            guard let output = entry.output else { return false }
            return FileManager.default.fileExists(atPath: output.path)
        }
    }

    init() {
        do {
            let directory = try Workspace(testing: testing)
            workspace = directory
            index = try directory.read()
            selectedLimit = index.limit
            if let mode = index.mode { select(mode) }
            directory.prune(keeping: index.recent)
        } catch { issue = Issue.from(error) }
    }

    func entry(_ id: UUID) -> Entry? {
        current.first { $0.id == id } ?? archiveEntries.first { $0.id == id }
    }

    func open(_ url: URL) {
        if work != nil || downloading || systemPanelOpen {
            externalQueue.append(url)
            return
        }
        if url.pathExtension.lowercased() == "pdfmbrule" {
            do { previewRule(try Rule.read(url)) } catch { issue = Issue.from(error) }
        } else {
            start([url])
        }
    }

    func systemPresentation(_ shown: Bool) {
        systemPanelOpen = shown
        if !shown { drainExternalQueue() }
    }

    private func drainExternalQueue() {
        guard work == nil, !downloading, !systemPanelOpen, !externalQueue.isEmpty else { return }
        let next = externalQueue.removeFirst()
        open(next)
    }

    func previewRule(_ token: String) {
        guard let bytes = Rule.decode(token) else { issue = .invalidRule; return }
        issue = nil
        screen = .rulePreview(bytes)
    }

    func apply(_ bytes: Int) {
        issue = nil
        select(.targetBytes(bytes))
        screen = .home
    }

    private func select(_ mode: CompressionMode) {
        switch mode {
        case .targetBytes(let bytes):
            selectedLimit = bytes
            byQuality = false
        case .quality(let quality):
            selectedQuality = quality
            byQuality = true
        }
    }

    func start(_ sources: [URL]) {
        guard !sources.isEmpty else { return }
        guard sources.count <= PDFImport.batchLimit else { issue = .tooMany; return }
        begin(sources, retry: nil, mode: mode, raster: false)
    }

    func retry(_ entry: Entry, mode: CompressionMode, raster: Bool = false) {
        guard let source = entry.original else { return }
        select(mode)
        begin([source], retry: entry, mode: mode, raster: raster)
    }

    func openLink() {
        issue = nil
        linkText = ""
        screen = .pdfLink
    }

    func closeLink() {
        guard !downloading else { return }
        linkText = ""
        issue = nil
        screen = .home
        drainExternalQueue()
    }

    func downloadLink() {
        guard work == nil, !downloading, let workspace else { return }
        guard let url = PDFURLImport.httpsURL(linkText) else { issue = .linkHTTPS; return }
        let mode = self.mode
        let updates = AsyncStream<PDFURLImport.Progress>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let configuration = URLSessionConfiguration.ephemeral
        #if DEBUG
        if testing { configuration.protocolClasses = [SeedPDFLinkProtocol.self] }
        #endif
        issue = nil
        downloading = true
        downloadStopping = false
        downloadProgress = nil
        let runner = Task.detached(priority: .userInitiated) {
            defer { updates.continuation.finish() }
            return try await PDFURLImport.fetch(url, into: workspace.downloads, configuration: configuration) {
                updates.continuation.yield($0)
            }
        }
        download = runner
        Task { [weak self] in
            for await update in updates.stream { self?.downloadProgress = update }
            let result = await runner.result
            guard let self else {
                if case .success(let url) = result {
                    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                }
                return
            }
            self.download = nil
            self.downloading = false
            self.downloadProgress = nil
            let cancelled = self.downloadStopping
            self.downloadStopping = false
            switch result {
            case .success(let url) where cancelled:
                try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                self.issue = .linkCancelled
            case .success(let url):
                self.linkText = ""
                self.begin([url], retry: nil, mode: mode, raster: false, staged: url.deletingLastPathComponent())
            case .failure(let error):
                let issue = Issue.from(error)
                if cancelled || issue == .cancelled {
                    self.issue = .linkCancelled
                } else {
                    self.issue = issue == .tooLarge ? .linkTooLarge : issue
                }
            }
            if self.work == nil { self.drainExternalQueue() }
        }
    }

    func cancelDownload() {
        guard downloading else { return }
        downloadStopping = true
        download?.cancel()
    }

    func cancel() {
        stopping = true
        worker?.cancel()
    }

    func discardActive() {
        guard work == nil, !downloading else { return }
        current = []
        fromBatch = false
        screen = .home
        try? workspace?.resetActive()
    }

    func checkExport(_ entry: Entry) -> URL? {
        guard let value = entry.result, let output = entry.exportable,
              (try? PDFImport.size(output)) == value.outputBytes else {
            issue = .writeFailed
            return nil
        }
        return output
    }

    func didSave(_ entry: Entry) {
        guard let value = entry.result, entry.exportable != nil else { return }
        var updated = index
        guard updated.ledger.record(entry.id, saved: value.savedBytes) else { return }
        if commit(updated) { reviewPending = true }
    }

    func markReview(version: String) -> Bool {
        reviewPending = false
        var updated = index
        return updated.ledger.request(version: version) && commit(updated)
    }

    func dismissMilestone(_ bytes: Int) {
        var updated = index
        updated.ledger.dismiss(bytes)
        _ = commit(updated)
    }

    func clearHistory() {
        guard let workspace else { return }
        var updated = index
        updated.recent = []
        if commit(updated) { workspace.prune(keeping: []) }
    }

    @discardableResult
    private func commit(_ next: Workspace.Index) -> Bool {
        do {
            guard let workspace else { throw Issue.writeFailed }
            try workspace.save(next)
            index = next
            return true
        } catch {
            issue = Issue.from(error)
            return false
        }
    }

    private func archive(_ entries: [Entry], mode: CompressionMode, workspace: Workspace) {
        let passed = entries.filter { $0.exportable != nil }
        guard !passed.isEmpty else { return }
        let files = FileManager.default
        var updated = index
        if case .targetBytes(let limit) = mode { updated.limit = limit }
        updated.mode = mode
        var recent: [Entry] = []
        for entry in passed {
            guard let output = entry.exportable, let bytes = entry.result?.outputBytes,
                  bytes <= 300_000_000 else { continue }
            let destination = workspace.archivedOutput(for: entry)
            do {
                _ = try workspace.folder(entry.id, in: workspace.archive)
                try files.copyItem(at: output, to: destination)
                guard try PDFImport.size(destination) == bytes else { throw Issue.writeFailed }
                recent.append(Entry(id: entry.id, name: entry.name, result: entry.result,
                                    storedName: entry.storedName, date: entry.date))
            } catch { issue = Issue.from(error) }
        }
        var bytes = 0
        updated.recent = Array((recent + updated.recent).prefix(10).prefix { entry in
            bytes += entry.result?.outputBytes ?? 0
            return bytes <= 300_000_000
        })
        _ = commit(updated)
        workspace.prune(keeping: index.recent)
    }

    private func begin(_ sources: [URL], retry: Entry?, mode: CompressionMode, raster: Bool, staged: URL? = nil) {
        var handedOff = false
        defer { if !handedOff, let staged { try? FileManager.default.removeItem(at: staged) } }
        guard work == nil, !downloading, let workspace else { return }
        issue = nil
        if retry == nil {
            do { try workspace.resetActive() } catch { issue = Issue.from(error); return }
            current = []
            fromBatch = false
        }
        jobMode = mode
        position = 1
        workingName = retry?.name ?? sources[0].lastPathComponent
        total = sources.count
        progress = .reading
        stopping = false
        screen = .working

        let updates = AsyncStream<WorkUpdate>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let runner = Task.detached(priority: .userInitiated) {
            defer {
                if let staged { try? FileManager.default.removeItem(at: staged) }
                updates.continuation.finish()
            }
            return Self.process(sources, retry: retry, mode: mode, raster: raster, staged: staged,
                                workspace: workspace, updates: updates.continuation)
        }
        handedOff = true
        worker = runner
        work = Task { [weak self] in
            for await update in updates.stream {
                self?.workingName = update.name
                self?.position = update.position
                self?.progress = update.progress
            }
            let entries = await runner.value
            guard let self else { return }
            self.worker = nil
            self.work = nil
            self.stopping = false
            if let retry, let first = entries.first, first.issue != .cancelled {
                self.current = self.current.map { $0.id == retry.id ? first : $0 }
                if let original = retry.original, original != first.original {
                    try? FileManager.default.removeItem(at: original.deletingLastPathComponent())
                }
            } else if retry == nil {
                self.current = entries
            }
            self.archive(entries, mode: mode, workspace: workspace)
            if let retry, entries.first?.issue == .cancelled {
                self.screen = .result(retry.id)
            } else if entries.count == 1, let first = entries.first {
                self.screen = first.issue == .cancelled ? .home : .result(first.id)
            } else {
                self.screen = .batch
            }
            self.drainExternalQueue()
        }
    }

    private struct WorkUpdate: Sendable {
        let name: String
        let position: Int
        let progress: PDFProgress
    }

    private nonisolated static func process(_ sources: [URL], retry: Entry?, mode: CompressionMode, raster: Bool,
                                           staged: URL?,
                                           workspace: Workspace,
                                           updates: AsyncStream<WorkUpdate>.Continuation) -> [Entry] {
        var entries: [Entry] = []
        var names: Set<String> = []
        for (index, source) in sources.enumerated() {
            let id = UUID()
            let name = retry?.name ?? source.lastPathComponent
            var runFolder: URL?
            var safeOriginal: URL?
            var outputName = retry?.storedName ?? PDFImport.outputName(name)
            do {
                try Task.checkCancellation()
                updates.yield(WorkUpdate(name: name, position: index + 1, progress: .reading))
                let folder = try workspace.folder(id, in: workspace.active)
                runFolder = folder
                let original = folder.appendingPathComponent(PDFImport.outputName(name, compressed: false))
                let base = (outputName as NSString).deletingPathExtension
                var suffix = 2
                while !names.insert(outputName.lowercased()).inserted {
                    outputName = "\(base)-\(suffix).pdf"
                    suffix += 1
                }
                let output = folder.appendingPathComponent(outputName)
                try PDFImport.copy(source, to: original)
                safeOriginal = original
                if let staged { try? FileManager.default.removeItem(at: staged) }
                let result = try PDFCompressor.compress(original, to: output, mode: mode, allowRasterization: raster) {
                    updates.yield(WorkUpdate(name: name, position: index + 1, progress: $0))
                }
                try Task.checkCancellation()
                entries.append(Entry(id: id, name: name, result: result, original: original,
                                     output: result.quality != nil && !result.canExport ? nil : output,
                                     storedName: outputName, requestedMode: mode))
            } catch {
                let issue = Issue.from(error)
                let retryable = [.writeFailed, .noSpace, .noImprovement].contains(issue)
                if (!retryable || safeOriginal == nil), let runFolder {
                    try? FileManager.default.removeItem(at: runFolder)
                }
                entries.append(Entry(id: id, name: name, issue: issue,
                                     original: retryable ? safeOriginal ?? retry?.original : nil,
                                     storedName: outputName, requestedMode: mode))
            }
        }
        return entries
    }
}
