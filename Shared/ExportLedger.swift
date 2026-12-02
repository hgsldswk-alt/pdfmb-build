import Foundation

struct ExportLedger: Codable {
    static let milestones = [100_000_000, 1_000_000_000]
    private(set) var savedIDs: Set<UUID> = []
    private(set) var days: Set<String> = []
    private(set) var total = 0
    private(set) var unlocked: Set<Int> = []
    private(set) var dismissed: Set<Int> = []
    private(set) var reviewVersions: Set<String> = []
    private(set) var lastReview: Date?

    var visibleMilestones: [Int] { Self.milestones.filter { unlocked.contains($0) && !dismissed.contains($0) } }

    @discardableResult
    mutating func record(_ id: UUID, saved: Int, date: Date = .now) -> Bool {
        guard savedIDs.insert(id).inserted else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        days.insert("\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)")
        total += min(max(0, saved), Int.max - total)
        unlocked.formUnion(Self.milestones.filter { total >= $0 })
        return true
    }

    mutating func dismiss(_ milestone: Int) { dismissed.insert(milestone) }

    func eligible(version: String, date: Date = .now) -> Bool {
        savedIDs.count >= 5 && days.count >= 3 && !reviewVersions.contains(version)
            && (lastReview.map { date.timeIntervalSince($0) >= 90 * 86_400 } ?? true)
    }

    mutating func request(version: String, date: Date = .now) -> Bool {
        guard eligible(version: version, date: date) else { return false }
        reviewVersions.insert(version)
        lastReview = date
        return true
    }
}
