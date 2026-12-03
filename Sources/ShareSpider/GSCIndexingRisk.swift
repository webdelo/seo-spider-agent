import Foundation

/// A property-wide signal based on Page Indexing snapshots. It deliberately
/// identifies a *possible* unwanted URL injection, not a confirmed breach:
/// a legitimate new catalogue can create the same initial pattern.
struct GSCIndexingSnapshot: Sendable, Hashable {
    var date: Date
    var indexed: Int
    var notIndexed: Int

    var total: Int { indexed + notIndexed }
    var notIndexedShare: Double { total > 0 ? Double(notIndexed) / Double(total) : 0 }
}

struct GSCIndexingRisk: Sendable, Hashable {
    var current: GSCIndexingSnapshot
    var weekGrowth: Double?
    var monthGrowth: Double?
    var canonicalSampleCount: Int
    var isolatedCanonicalCount: Int
    var rapidGrowth: Bool
    var possibleInjection: Bool

    var currentShareText: String {
        "\(Self.percent(current.notIndexedShare)) (\(current.notIndexed) of \(current.total))"
    }

    static func percent(_ value: Double) -> String {
        String(format: "%.1f%%", value * 100)
    }

    static func growthText(_ value: Double?) -> String {
        guard let value else { return "Need an earlier GSC snapshot" }
        return String(format: "%+.1f%%", value * 100)
    }
}

enum GSCIndexingRiskDetector {
    /// A weekly jump of at least 20% and 50 URLs, or a monthly jump of at
    /// least 50% and 100 URLs, is worth investigating. These conservative
    /// thresholds avoid alarming small sites over a few normal exclusions.
    static func evaluate(report: GSCSiteReport?, records: [CrawlRecord], history: [GSCIndexingSnapshot], now: Date = Date()) -> GSCIndexingRisk? {
        guard let report else { return nil }
        let current = GSCIndexingSnapshot(date: now, indexed: report.count("indexed"), notIndexed: report.count("not-indexed"))
        guard current.total > 0 else { return nil }

        func baseline(days: Int) -> GSCIndexingSnapshot? {
            let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: now) ?? now
            return history.filter { $0.date <= cutoff && $0.total > 0 }.max { $0.date < $1.date }
        }
        func growth(from snapshot: GSCIndexingSnapshot?) -> Double? {
            guard let snapshot, snapshot.notIndexed > 0 else { return nil }
            return Double(current.notIndexed - snapshot.notIndexed) / Double(snapshot.notIndexed)
        }

        let weekBase = baseline(days: 7)
        let monthBase = baseline(days: 30)
        let weekGrowth = growth(from: weekBase)
        let monthGrowth = growth(from: monthBase)
        let weeklyRapid = (weekGrowth ?? 0) >= 0.20 && current.notIndexed - (weekBase?.notIndexed ?? current.notIndexed) >= 50
        let monthlyRapid = (monthGrowth ?? 0) >= 0.50 && current.notIndexed - (monthBase?.notIndexed ?? current.notIndexed) >= 100
        let rapidGrowth = weeklyRapid || monthlyRapid

        let crawlURLs = Set(records.map { normalized($0.url.absoluteString) })
        let canonicalURLs = Array((report.metrics.first(where: { $0.key == "canonical" })?.examples ?? []).prefix(10))
        let isolated = canonicalURLs.filter { !crawlURLs.contains(normalized($0)) }
        let isolatedEnough = canonicalURLs.count >= 5 && Double(isolated.count) / Double(canonicalURLs.count) >= 0.70

        return GSCIndexingRisk(
            current: current,
            weekGrowth: weekGrowth,
            monthGrowth: monthGrowth,
            canonicalSampleCount: canonicalURLs.count,
            isolatedCanonicalCount: isolated.count,
            rapidGrowth: rapidGrowth,
            possibleInjection: rapidGrowth && isolatedEnough
        )
    }

    private static func normalized(_ value: String) -> String {
        guard var components = URLComponents(string: value) else { return value.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        components.query = nil
        components.fragment = nil
        components.path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return components.string?.lowercased() ?? value.lowercased()
    }
}
