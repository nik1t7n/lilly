import Foundation

struct TokenUsage: Codable, Hashable, Sendable {
    var input: Int64 = 0
    var cachedInput: Int64 = 0
    var cacheWriteInput: Int64 = 0
    var output: Int64 = 0
    var reasoningOutput: Int64 = 0
    var total: Int64 = 0

    static func + (lhs: Self, rhs: Self) -> Self {
        .init(
            input: lhs.input + rhs.input,
            cachedInput: lhs.cachedInput + rhs.cachedInput,
            cacheWriteInput: lhs.cacheWriteInput + rhs.cacheWriteInput,
            output: lhs.output + rhs.output,
            reasoningOutput: lhs.reasoningOutput + rhs.reasoningOutput,
            total: lhs.total + rhs.total
        )
    }

    static func - (lhs: Self, rhs: Self) -> Self {
        .init(
            input: lhs.input - rhs.input,
            cachedInput: lhs.cachedInput - rhs.cachedInput,
            cacheWriteInput: lhs.cacheWriteInput - rhs.cacheWriteInput,
            output: lhs.output - rhs.output,
            reasoningOutput: lhs.reasoningOutput - rhs.reasoningOutput,
            total: lhs.total - rhs.total
        )
    }

    var isNonNegative: Bool {
        input >= 0 && cachedInput >= 0 && cacheWriteInput >= 0 && output >= 0
            && reasoningOutput >= 0 && total >= 0
    }
}

struct StatisticsRequestPoint: Identifiable, Codable, Hashable, Sendable {
    var id: Int { lastSequence }
    var firstSequence: Int
    var lastSequence: Int
    var timestamp: Date?
    var requestCount: Int
    var model: String
    var effort: String
    var serviceTier: String
    var usage: TokenUsage
    var contextWindow: Int64
    var peakContextRatio: Double
    var apiCost: Double?
    var sourceBytes: Int64

    func merged(with other: Self) -> Self {
        .init(
            firstSequence: firstSequence,
            lastSequence: other.lastSequence,
            timestamp: other.timestamp ?? timestamp,
            requestCount: requestCount + other.requestCount,
            model: model == other.model ? model : "Mixed",
            effort: effort == other.effort ? effort : "Mixed",
            serviceTier: serviceTier == other.serviceTier ? serviceTier : "Mixed",
            usage: usage + other.usage,
            contextWindow: other.contextWindow > 0 ? other.contextWindow : contextWindow,
            peakContextRatio: max(peakContextRatio, other.peakContextRatio),
            apiCost: apiCost.flatMap { left in other.apiCost.map { left + $0 } },
            sourceBytes: max(sourceBytes, other.sourceBytes)
        )
    }
}

struct StatisticsModelUsage: Codable, Hashable, Sendable {
    var model: String
    var requests: Int = 0
    var usage = TokenUsage()
    var apiCost: Double = 0
    var cacheSavings: Double = 0
    var longContextPremium: Double = 0
    var pricedRequests: Int = 0
    var unpricedRequests: Int = 0
}

struct StatisticsToolUsage: Identifiable, Codable, Hashable, Sendable {
    var id: String { name }
    var name: String
    var calls: Int = 0
    var completed: Int = 0
    var observedFailures: Int = 0
    var outputBytes: Int64 = 0
    var repeatedCalls: Int = 0
}

struct StatisticsFileUsage: Identifiable, Codable, Hashable, Sendable {
    var id: String { path }
    var path: String
    var references: Int = 0
}

struct StatisticsTurnPoint: Identifiable, Codable, Hashable, Sendable {
    var id: String { turnID }
    let turnID: String
    let timestamp: Date?
    let durationMS: Int64?
    let timeToFirstTokenMS: Int64?
    let sourceBytes: Int64
    let growthBytes: Int64?
}

struct StatisticsStoryEvent: Identifiable, Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case model
        case compaction
        case failure
        case largeOutput
        case turn
        case fork
    }

    let id: String
    let timestamp: Date?
    let kind: Kind
    let title: String
    let detail: String
}

struct SessionStatistics: Codable, Hashable, Sendable {
    var usage = TokenUsage()
    var requestCount = 0
    var pricedRequestCount = 0
    var unpricedRequestCount = 0
    var apiCost: Double = 0
    var cacheSavings: Double = 0
    var longContextPremium: Double = 0
    var longContextRequests = 0
    var peakContextRatio: Double = 0
    var peakContextTokens: Int64 = 0
    var peakContextWindow: Int64 = 0
    var modelSwitches = 0
    var compactions = 0
    var completedTurns = 0
    var totalTurnDurationMS: Int64 = 0
    var totalTimeToFirstTokenMS: Int64 = 0
    var timedTurns = 0
    var forkedFromID: String?
    var modelUsage: [String: StatisticsModelUsage] = [:]
    var toolUsage: [String: StatisticsToolUsage] = [:]
    var fileUsage: [String: StatisticsFileUsage] = [:]
    var requestPoints: [StatisticsRequestPoint] = []
    var recentTurns: [StatisticsTurnPoint] = []
    var story: [StatisticsStoryEvent] = []
    var maxRequest: StatisticsRequestPoint?
    var largestToolName: String?
    var largestToolOutputBytes: Int64 = 0

    var cacheReuseRatio: Double? {
        guard usage.input > 0 else { return nil }
        return Double(usage.cachedInput) / Double(usage.input)
    }

    var averageTimeToFirstTokenMS: Int64? {
        timedTurns > 0 ? totalTimeToFirstTokenMS / Int64(timedTurns) : nil
    }

    var hasPartialPricing: Bool { pricedRequestCount > 0 && unpricedRequestCount > 0 }
    var hasPricing: Bool { pricedRequestCount > 0 }
}

struct APIPriceResult: Sendable {
    let cost: Double
    let noCacheCost: Double
    let shortContextCost: Double
    let isLongContext: Bool
}

enum OpenAIPricingCatalog {
    static let effectiveDate = "July 28, 2026"
    static let sourceURL = URL(string: "https://developers.openai.com/api/docs/pricing")!
    static let longContextThreshold: Int64 = 272_000

    private struct Rates {
        let input: Double
        let cached: Double?
        let cacheWrite: Double?
        let output: Double
    }

    private struct Entry {
        let standard: Rates
        let long: Rates?
        let priority: Rates?
        let chargesCacheWrites: Bool
    }

    private static let entries: [String: Entry] = [
        "gpt-5.6-sol": .init(
            standard: .init(input: 5, cached: 0.5, cacheWrite: 6.25, output: 30),
            long: .init(input: 10, cached: 1, cacheWrite: 12.5, output: 45),
            priority: .init(input: 10, cached: 1, cacheWrite: 12.5, output: 60),
            chargesCacheWrites: true
        ),
        "gpt-5.6-terra": .init(
            standard: .init(input: 2.5, cached: 0.25, cacheWrite: 3.125, output: 15),
            long: .init(input: 5, cached: 0.5, cacheWrite: 6.25, output: 22.5),
            priority: .init(input: 5, cached: 0.5, cacheWrite: 6.25, output: 30),
            chargesCacheWrites: true
        ),
        "gpt-5.6-luna": .init(
            standard: .init(input: 1, cached: 0.1, cacheWrite: 1.25, output: 6),
            long: .init(input: 2, cached: 0.2, cacheWrite: 2.5, output: 9),
            priority: .init(input: 2, cached: 0.2, cacheWrite: 2.5, output: 12),
            chargesCacheWrites: true
        ),
        "gpt-5.5": legacy(5, 0.5, 30, long: (10, 1, 45), priority: (12.5, 1.25, 75)),
        "gpt-5.5-pro": legacy(30, nil, 180, long: (60, nil, 270), priority: nil),
        "gpt-5.4": legacy(2.5, 0.25, 15, long: (5, 0.5, 22.5), priority: (5, 0.5, 30)),
        "gpt-5.4-mini": legacy(0.75, 0.075, 4.5, long: nil, priority: (1.5, 0.15, 9)),
        "gpt-5.4-nano": legacy(0.2, 0.02, 1.25, long: nil, priority: nil),
        "gpt-5.4-pro": legacy(30, nil, 180, long: (60, nil, 270), priority: nil),
        "gpt-5.3-codex": legacy(1.75, 0.175, 14, long: nil, priority: (3.5, 0.35, 28)),
        "gpt-5.2-codex": legacy(1.75, 0.175, 14, long: nil, priority: (3.5, 0.35, 28))
    ]

    private static func legacy(
        _ input: Double,
        _ cached: Double?,
        _ output: Double,
        long: (Double, Double?, Double)?,
        priority: (Double, Double?, Double)?
    ) -> Entry {
        .init(
            standard: .init(input: input, cached: cached, cacheWrite: nil, output: output),
            long: long.map { .init(input: $0.0, cached: $0.1, cacheWrite: nil, output: $0.2) },
            priority: priority.map { .init(input: $0.0, cached: $0.1, cacheWrite: nil, output: $0.2) },
            chargesCacheWrites: false
        )
    }

    static func price(model: String, serviceTier: String, usage: TokenUsage) -> APIPriceResult? {
        guard let entry = entries[model.lowercased()] else { return nil }
        let isLong = usage.input > longContextThreshold
        let rates: Rates
        switch serviceTier.lowercased() {
        case "", "default", "standard", "auto":
            if isLong {
                guard let long = entry.long else { return nil }
                rates = long
            } else {
                rates = entry.standard
            }
        case "priority", "fast":
            guard !isLong, let priority = entry.priority else { return nil }
            rates = priority
        default:
            return nil
        }

        let cached = min(usage.cachedInput, usage.input)
        let writes = entry.chargesCacheWrites
            ? min(usage.cacheWriteInput, max(0, usage.input - cached))
            : 0
        let uncached = max(0, usage.input - cached - writes)
        guard cached == 0 || rates.cached != nil,
              writes == 0 || rates.cacheWrite != nil else { return nil }

        let cost = money(uncached, rates.input)
            + money(cached, rates.cached ?? 0)
            + money(writes, rates.cacheWrite ?? 0)
            + money(usage.output, rates.output)
        let noCache = money(usage.input, rates.input) + money(usage.output, rates.output)
        let short = money(uncached, entry.standard.input)
            + money(cached, entry.standard.cached ?? 0)
            + money(writes, entry.standard.cacheWrite ?? 0)
            + money(usage.output, entry.standard.output)
        return .init(cost: cost, noCacheCost: noCache, shortContextCost: short, isLongContext: isLong)
    }

    private static func money(_ tokens: Int64, _ rate: Double) -> Double {
        Double(tokens) * rate / 1_000_000
    }
}

