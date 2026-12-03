import Foundation

enum PDFImport {
    static let batchLimit = 10
    static let byteLimit = 2_000_000_000

    static func coordinated<T>(_ url: URL, read: (URL) throws -> T) throws -> T {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let original = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        var coordinationError: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { readable in
            result = Result { try read(readable) }
        }
        if coordinationError == nil, let result { return try result.get() }
        if original?.isUbiquitousItem == true { throw Issue.cloud }
        throw Issue.unreadable
    }

    static func copy(_ url: URL, to destination: URL) throws {
        try coordinated(url) { readable in
            let info = try readable.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey,
                                                            .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
            if info.ubiquitousItemDownloadingStatus == .notDownloaded { throw Issue.cloud }
            guard info.isRegularFile == true, let bytes = info.fileSize else { throw Issue.unreadable }
            guard bytes > 0 else { throw Issue.invalidPDF }
            guard bytes <= byteLimit else { throw Issue.tooLarge }
            try Task.checkCancellation()
            try FileManager.default.copyItem(at: readable, to: destination)
            guard try size(destination) == bytes else { throw Issue.unreadable }
        }
    }

    static func size(_ url: URL) throws -> Int {
        var current = url
        current.removeCachedResourceValue(forKey: .fileSizeKey)
        guard let size = try current.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw Issue.unreadable }
        return size
    }

    static func outputName(_ source: String, compressed: Bool = true) -> String {
        let safe = (source as NSString).lastPathComponent
        let base = (safe as NSString).deletingPathExtension
        var length = 0
        let trimmed = base.unicodeScalars.prefix { scalar in
            length += String(scalar).utf8.count
            return length <= 200
        }
        let name = base.isEmpty || base.hasPrefix(".") ? "PDF" : trimmed.map { String($0) }.joined()
        return name + (compressed ? "-compressed.pdf" : ".pdf")
    }
}
