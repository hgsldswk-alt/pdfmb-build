import Foundation

enum CompressionMode: Codable, Equatable, Sendable {
    case targetBytes(Int)
    case quality(CompressionQuality)

    static let standard: Self = .targetBytes(Limit.standard)

    var label: String {
        switch self {
        case .targetBytes(let bytes): L.f("work.target", Limit.label(bytes))
        case .quality(let quality): L.f("quality.selected", quality.label)
        }
    }
}

enum CompressionQuality: Codable, Equatable, Sendable {
    case detail, balanced, compact, custom(Int)

    static let presets: [Self] = [.detail, .balanced, .compact]

    var strength: Int {
        switch self {
        case .detail: 20
        case .balanced: 50
        case .compact: 80
        case .custom(let value): min(100, max(0, value))
        }
    }

    var label: String {
        switch self {
        case .detail: L.t("quality.detail")
        case .balanced: L.t("quality.balanced")
        case .compact: L.t("quality.compact")
        case .custom: L.f("quality.customValue", formattedStrength)
        }
    }

    var formattedStrength: String {
        (Double(strength) / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }
}

enum Limit {
    static let minimum = 100_000
    static let maximum = 2_000_000_000
    static let standard = 2_000_000
    static let presets = [standard, 5_000_000, 10_000_000]

    static func parse(_ input: String, locale: Locale = .current) -> Int? {
        let separator = locale.decimalSeparator ?? "."
        let parts = input.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: separator)
        guard let whole = parts.first, !whole.isEmpty, whole.count <= 4, parts.count <= 2,
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let units = Int(whole) else { return nil }
        let fraction = parts.count == 2 ? parts[1] : ""
        guard fraction.count <= 2 else { return nil }
        let bytes = units * 1_000_000 + (Int(fraction) ?? 0) * (fraction.count == 1 ? 100_000 : 10_000)
        return (minimum...maximum).contains(bytes) ? bytes : nil
    }

    static func number(_ bytes: Int, locale: Locale = .current) -> String {
        (Double(bytes) / 1_000_000).formatted(.number.locale(locale).precision(.fractionLength(0...2)))
    }

    static func label(_ bytes: Int, exact: Bool = false) -> String {
        let value = exact ? (Double(bytes) / 1_000_000).formatted(.number.precision(.fractionLength(0...6))) : number(bytes)
        return value + " MB"
    }
    static func input(_ bytes: Int) -> String {
        (Double(bytes) / 1_000_000).formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }
    static func fits(_ bytes: Int, within limit: Int) -> Bool { bytes > 0 && bytes <= limit }
}

enum Rule {
    static let prefix = "PDFMB1:"
    static func encode(_ bytes: Int) -> String { prefix + String(bytes) }

    static func decode(_ text: String) -> Int? {
        guard text.utf8.count <= 64, text.hasPrefix(prefix) else { return nil }
        let value = text.dropFirst(prefix.count)
        guard !value.isEmpty, value.first != "0", value.utf8.allSatisfy({ (48...57).contains($0) }),
              let bytes = Int(value), (Limit.minimum...Limit.maximum).contains(bytes) else { return nil }
        return bytes
    }

    static func read(_ url: URL) throws -> String {
        try PDFImport.coordinated(url) { readable in
            let handle = try FileHandle(forReadingFrom: readable)
            defer { try? handle.close() }
            let bytes = try handle.read(upToCount: 65) ?? Data()
            guard bytes.count <= 64, let text = String(data: bytes, encoding: .utf8), decode(text) != nil else {
                throw Issue.invalidRule
            }
            return text
        }
    }
}

enum L {
    static func t(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: nil, table: "Localizable")
    }

    static func f(_ key: String, _ args: CVarArg...) -> String {
        String(format: t(key), locale: .current, arguments: args)
    }
}

enum Issue: String, Error, Codable, Sendable {
    case unreadable, cloud, invalidPDF, protectedPDF, interactivePDF, noSpace, writeFailed, tooLarge
    case tooMany, invalidLimit, invalidRule, cancelled, noImprovement
    case linkHTTPS, linkNetwork, linkInterrupted, linkHTTP, linkWebPage, linkCancelled, linkTooLarge

    var message: String { L.t("issue." + rawValue) }

    static func from(_ error: Error) -> Issue {
        if let issue = error as? Issue { return issue }
        if error is CancellationError { return .cancelled }
        let ns = error as NSError
        if (ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError)
            || (ns.domain == NSPOSIXErrorDomain && ns.code == 28) { return .noSpace }
        if ns.domain == NSCocoaErrorDomain,
           [NSFileReadUnknownError, NSFileReadNoPermissionError, NSFileReadNoSuchFileError,
            NSFileReadUnsupportedSchemeError].contains(ns.code) { return .unreadable }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError, underlying != ns,
           from(underlying) == .noSpace { return .noSpace }
        return .writeFailed
    }
}
