import Foundation

struct Entry: Identifiable, Codable, Sendable {
    let id: UUID
    let name: String
    var result: PDFCompression?
    var issue: Issue?
    var original: URL?
    var output: URL?
    var storedName: String?
    var requestedMode: CompressionMode?
    let date: Date

    init(id: UUID = UUID(), name: String, result: PDFCompression? = nil, issue: Issue? = nil,
         original: URL? = nil, output: URL? = nil, storedName: String? = nil,
         requestedMode: CompressionMode? = nil, date: Date = .now) {
        self.id = id
        self.name = name
        self.result = result
        self.issue = issue
        self.original = original
        self.output = output
        self.storedName = storedName
        self.requestedMode = requestedMode
        self.date = date
    }

    var mode: CompressionMode { result?.mode ?? requestedMode ?? .standard }
    var exportable: URL? { result?.canExport == true ? output : nil }
}

struct Workspace {
    struct Index: Codable {
        var schema = 1
        var limit = Limit.standard
        var mode: CompressionMode?
        var recent: [Entry] = []
        var ledger = ExportLedger()
    }

    let root: URL
    let active: URL
    let archive: URL
    let downloads: URL
    private var indexURL: URL { root.appendingPathComponent("index.json") }

    init(testing: Bool) throws {
        let files = FileManager.default
        root = try files.url(for: .applicationSupportDirectory, in: .userDomainMask,
                             appropriateFor: nil, create: true)
            .appendingPathComponent(testing ? "PDFMB-Tests" : "PDFMB", isDirectory: true)
        if testing, files.fileExists(atPath: root.path) { try files.removeItem(at: root) }
        let shares = files.temporaryDirectory.appendingPathComponent("PDFMBShare", isDirectory: true)
        try? files.removeItem(at: shares)
        active = root.appendingPathComponent("Active", isDirectory: true)
        archive = root.appendingPathComponent("Recent", isDirectory: true)
        downloads = root.appendingPathComponent("Downloads", isDirectory: true)
        try files.createDirectory(at: archive, withIntermediateDirectories: true)
        if files.fileExists(atPath: active.path) { try files.removeItem(at: active) }
        if files.fileExists(atPath: downloads.path) { try files.removeItem(at: downloads) }
        try files.createDirectory(at: active, withIntermediateDirectories: true)
        var excluded = root
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try excluded.setResourceValues(flags)
    }

    func read() throws -> Index {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return Index() }
        let index = try JSONDecoder().decode(Index.self, from: Data(contentsOf: indexURL))
        guard index.schema == 1 else { throw Issue.unreadable }
        return index
    }

    func folder(_ id: UUID, in parent: URL) throws -> URL {
        let url = parent.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func archivedOutput(for entry: Entry) -> URL {
        archive.appendingPathComponent(entry.id.uuidString, isDirectory: true)
            .appendingPathComponent(entry.storedName ?? PDFImport.outputName(entry.name))
    }

    func save(_ index: Index) throws {
        try JSONEncoder().encode(index).write(to: indexURL, options: .atomic)
    }

    func prune(keeping entries: [Entry]) {
        let retained = Set(entries.map { $0.id.uuidString })
        let children = (try? FileManager.default.contentsOfDirectory(at: archive, includingPropertiesForKeys: nil)) ?? []
        for child in children where !retained.contains(child.lastPathComponent) {
            try? FileManager.default.removeItem(at: child)
        }
    }

    func resetActive() throws {
        let files = FileManager.default
        if files.fileExists(atPath: active.path) { try files.removeItem(at: active) }
        try files.createDirectory(at: active, withIntermediateDirectories: true)
    }
}
