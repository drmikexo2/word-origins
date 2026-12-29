import Foundation

public struct CompanionRecommendation: Hashable, Identifiable, Sendable {
    public var id: String { pack.id }
    public let pack: LanguagePack
    public let linkCount: Int
    public let reason: String
    public let citationSummary: String?

    public init(pack: LanguagePack, linkCount: Int, reason: String, citationSummary: String? = nil) {
        self.pack = pack
        self.linkCount = linkCount
        self.reason = reason
        self.citationSummary = citationSummary
    }
}

public struct AggregatedRecommendation: Hashable, Identifiable, Sendable {
    public var id: String { pack.id }
    public let pack: LanguagePack
    public let sourcePackNames: [String]
    public let totalLinks: Int
    public let primaryReason: String
    public let citationSummary: String?
    public let score: Double

    public init(
        pack: LanguagePack,
        sourcePackNames: [String],
        totalLinks: Int,
        primaryReason: String,
        citationSummary: String? = nil,
        score: Double
    ) {
        self.pack = pack
        self.sourcePackNames = sourcePackNames
        self.totalLinks = totalLinks
        self.primaryReason = primaryReason
        self.citationSummary = citationSummary
        self.score = score
    }

    public var sourceSummary: String {
        switch sourcePackNames.count {
        case 0: return ""
        case 1: return "For \(sourcePackNames[0])"
        case 2: return "For \(sourcePackNames[0]) & \(sourcePackNames[1])"
        default: return "For \(sourcePackNames[0]), \(sourcePackNames[1]) +\(sourcePackNames.count - 2)"
        }
    }
}

public enum RecommendationEngine {
    /// Suggests starter packs prioritized by the user's macOS preferred languages,
    /// followed by curated starterRank order.
    public static func starterPacks(
        preferredLocales: [String] = Locale.preferredLanguages,
        catalog: CatalogManifest,
        limit: Int = 6
    ) -> [LanguagePack] {
        let normalizedLocales = preferredLocales.map {
            $0.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? $0.lowercased()
        }

        var picked: [LanguagePack] = []
        var seen = Set<String>()

        for localeCode in normalizedLocales {
            for pack in catalog.packs where !seen.contains(pack.id) {
                if pack.localePrefixes.contains(localeCode) {
                    picked.append(pack)
                    seen.insert(pack.id)
                }
            }
        }

        let remaining = catalog.packs
            .filter { !seen.contains($0.id) }
            .sorted {
                if $0.starterRank != $1.starterRank { return $0.starterRank < $1.starterRank }
                return $0.name < $1.name
            }

        for pack in remaining {
            if picked.count >= limit { break }
            picked.append(pack)
        }
        return Array(picked.prefix(limit))
    }

    /// Direct top companion languages for a single selected pack (e.g., selecting Japanese -> Chinese, English, Proto-Languages, Dutch, Portuguese, Sanskrit).
    public static func companions(
        for packId: String,
        excluding activeIDs: Set<String> = [],
        catalog: CatalogManifest,
        limit: Int = 6
    ) -> [CompanionRecommendation] {
        guard let source = catalog.pack(id: packId) else { return [] }
        var excluded = activeIDs
        excluded.insert(packId)

        let byId = Dictionary(uniqueKeysWithValues: catalog.packs.map { ($0.id, $0) })
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal

        return source.companions.compactMap { edge -> CompanionRecommendation? in
            guard !excluded.contains(edge.packId), let target = byId[edge.packId] else { return nil }
            let citationText: String? = edge.linkCount > 0
                ? Self.formatCitedInWords(count: edge.linkCount, languageName: source.name, formatter: formatter)
                : nil
            let reason: String
            if let hint = edge.reason, !hint.isEmpty {
                reason = hint
            } else if let citationText {
                reason = citationText
            } else {
                reason = "Frequently paired with \(source.name)"
            }
            return CompanionRecommendation(
                pack: target,
                linkCount: edge.linkCount,
                reason: reason,
                citationSummary: edge.linkCount >= 10 ? citationText : nil
            )
        }
        .prefix(limit)
        .map { $0 }
    }

    private static func formatCitedInWords(
        count: Int,
        languageName: String?,
        formatter: NumberFormatter
    ) -> String {
        let countStr = formatter.string(from: NSNumber(value: count)) ?? "\(count)"
        let noun = count == 1 ? "word" : "words"
        if let languageName, !languageName.isEmpty {
            return "Cited in \(countStr) \(languageName) \(noun)"
        }
        return "Cited in \(countStr) \(noun)"
    }

    /// Dynamically aggregates companion recommendations across ALL installed/selected packs.
    /// Normalizes per-source weights so smaller packs (e.g. Japanese) retain strong influence alongside huge packs (e.g. English).
    public static func recommendedPacks(
        for activePackIDs: Set<String>,
        catalog: CatalogManifest,
        limit: Int = 6
    ) -> [AggregatedRecommendation] {
        guard !activePackIDs.isEmpty else { return [] }
        let byId = Dictionary(uniqueKeysWithValues: catalog.packs.map { ($0.id, $0) })

        struct Acc {
            var score: Double = 0
            var totalLinks: Int = 0
            var sources: [(name: String, links: Int, hint: String?)] = []
        }

        var buckets: [String: Acc] = [:]

        for sourceId in activePackIDs.sorted() {
            guard let source = byId[sourceId] else { continue }
            let maxLinks = Double(max(source.companions.map(\.linkCount).max() ?? 1, 1))
            for (rank, edge) in source.companions.enumerated() {
                guard !activePackIDs.contains(edge.packId), byId[edge.packId] != nil else { continue }
                let normalizedLinks = edge.linkCount > 0
                    ? log1p(Double(edge.linkCount)) / log1p(maxLinks)
                    : max(0.15, 0.55 - Double(rank) * 0.08)
                let hintBonus = (edge.reason != nil) ? 0.12 : 0.0
                var acc = buckets[edge.packId] ?? Acc()
                acc.score += normalizedLinks + hintBonus
                acc.totalLinks += edge.linkCount
                acc.sources.append((source.name, edge.linkCount, edge.reason))
                buckets[edge.packId] = acc
            }
        }

        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal

        return buckets.compactMap { targetId, acc -> AggregatedRecommendation? in
            guard let target = byId[targetId] else { return nil }
            let orderedSources = acc.sources.sorted {
                if $0.links != $1.links { return $0.links > $1.links }
                return $0.name < $1.name
            }
            let topSource = orderedSources[0]
            let citationText: String? = acc.totalLinks > 0
                ? Self.formatCitedInWords(
                    count: acc.totalLinks,
                    languageName: orderedSources.count == 1 ? topSource.name : nil,
                    formatter: formatter
                )
                : nil
            let reason: String
            if let hint = topSource.hint, !hint.isEmpty {
                reason = hint
            } else if let citationText {
                reason = citationText
            } else {
                reason = "Recommended companion"
            }
            return AggregatedRecommendation(
                pack: target,
                sourcePackNames: orderedSources.map(\.name),
                totalLinks: acc.totalLinks,
                primaryReason: reason,
                citationSummary: acc.totalLinks >= 10 ? citationText : nil,
                score: acc.score
            )
        }
        .sorted {
            if abs($0.score - $1.score) > 0.0001 { return $0.score > $1.score }
            if $0.totalLinks != $1.totalLinks { return $0.totalLinks > $1.totalLinks }
            return $0.pack.starterRank < $1.pack.starterRank
        }
        .prefix(limit)
        .map { $0 }
    }
}
