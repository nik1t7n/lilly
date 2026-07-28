import Charts
import SwiftUI

struct SessionStatisticsView: View {
    let session: CodexSession
    let report: SessionScanReport
    let actionThreshold: Int64
    private let renderedPoints: [StatisticsRequestPoint]
    private let renderedCostPoints: [StatisticsRequestPoint]

    @State private var metric: Metric = .context
    @State private var selectedSequence: Int?

    private var stats: SessionStatistics { report.statistics }

    init(session: CodexSession, report: SessionScanReport, actionThreshold: Int64) {
        self.session = session
        self.report = report
        self.actionThreshold = actionThreshold
        renderedPoints = Self.compactForDisplay(report.statistics.requestPoints)
        renderedCostPoints = Self.compactForDisplay(report.statistics.requestPoints.filter { $0.apiCost != nil })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            kpis
            activityChart

            HStack(alignment: .top, spacing: 16) {
                costComposition
                contextPressure
            }

            HStack(alignment: .top, spacing: 16) {
                toolActivity
                fileHotspots
            }

            signals
            story
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Session Statistics")
                    .font(.title2.weight(.bold))
                Text("Measured from the persisted Codex rollout")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 5) {
                Label("Observed rollout", systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                Text(report.sourceSize.lillyFileSize)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var kpis: some View {
        HStack(spacing: 0) {
            KPI(title: "API equivalent", value: costLabel, detail: costDetail, icon: "dollarsign", tint: .green)
            Divider().frame(height: 52)
            KPI(title: "Observed tokens", value: compact(stats.usage.total), detail: "\(stats.requestCount.formatted()) requests", icon: "text.word.spacing", tint: .blue)
            Divider().frame(height: 52)
            KPI(title: "Cache reuse", value: percentage(stats.cacheReuseRatio), detail: "\(compact(stats.usage.cachedInput)) cached input", icon: "bolt.fill", tint: .orange)
            Divider().frame(height: 52)
            KPI(title: "Active time", value: duration(stats.totalTurnDurationMS), detail: "\(stats.completedTurns.formatted()) completed turns", icon: "clock.fill", tint: .purple)
        }
        .padding(.vertical, 16)
        .statisticsSurface()
    }

    private var activityChart: some View {
        let points = chartPoints
        let selectedPoint = selectedSequence.flatMap { nearestStatisticsPoint(to: $0, in: points) }
        let selection = Binding<Int?>(
            get: { selectedSequence },
            set: { rawValue in
                let snapped = rawValue.flatMap { nearestStatisticsPoint(to: $0, in: points)?.lastSequence }
                if selectedSequence != snapped { selectedSequence = snapped }
            }
        )

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Session activity")
                        .font(.headline)
                    Text(metric.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Metric", selection: $metric) {
                    ForEach(Metric.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 390)
            }

            if points.isEmpty {
                empty("No token-count events were recorded", icon: "chart.xyaxis.line")
            } else {
                Chart {
                    ForEach(points) { point in
                        AreaMark(
                            x: .value("Sequence", point.lastSequence),
                            y: .value(metric.rawValue, metric.value(point))
                        )
                        .foregroundStyle(metric.color.opacity(0.10))
                        .interpolationMethod(.monotone)

                        LineMark(
                            x: .value("Sequence", point.lastSequence),
                            y: .value(metric.rawValue, metric.value(point))
                        )
                        .foregroundStyle(metric.color)
                        .lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                    }

                    if let selectedPoint {
                        RuleMark(x: .value("Selected", selectedPoint.lastSequence))
                            .foregroundStyle(.secondary.opacity(0.5))
                    }
                }
                .chartXSelection(value: selection)
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        if let point = selectedPoint,
                           let plotFrame = proxy.plotFrame,
                           let plotX = proxy.position(forX: point.lastSequence) {
                            let frame = geometry[plotFrame]
                            chartAnnotation(point)
                                .frame(width: 148, alignment: .leading)
                                .offset(
                                    x: min(
                                        max(frame.minX + plotX - 74, frame.minX),
                                        geometry.size.width - 148
                                    ),
                                    y: max(0, frame.minY + 8)
                                )
                                .allowsHitTesting(false)
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine().foregroundStyle(.separator.opacity(0.35))
                        AxisValueLabel(metric.axisLabel(value.as(Double.self) ?? 0))
                    }
                }
                .chartXAxis(.hidden)
                .frame(height: 220)
                .accessibilityLabel("Session \(metric.rawValue.lowercased()) chart")
            }
        }
        .padding(16)
        .statisticsSurface()
    }

    private var costComposition: some View {
        StatisticPanel(title: "Cost & model mix", icon: "creditcard.fill", help: "API-equivalent cost computed from observed token counters, exact model IDs, service tier, cache use, and the official rate card. This is not your ChatGPT subscription bill.") {
            if stats.hasPricing {
                HStack(alignment: .firstTextBaseline) {
                    Text(costLabel).font(.title2.weight(.bold).monospacedDigit())
                    if stats.hasPartialPricing { Text("Partial").badge(.orange) }
                    Spacer()
                    Link("Rate card", destination: OpenAIPricingCatalog.sourceURL)
                        .font(.caption)
                }
                Text("Pricing checked \(OpenAIPricingCatalog.effectiveDate)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                ForEach(modelRows.prefix(5), id: \.model) { row in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.model).font(.caption.weight(.semibold)).lineLimit(1)
                            Text("\(row.requests.formatted()) requests")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(row.pricedRequests > 0 ? money(row.apiCost) : "Unavailable")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(row.pricedRequests > 0 ? .primary : .secondary)
                    }
                }
            } else {
                empty("Pricing unavailable for the observed model or tier", icon: "dollarsign.slash")
            }
        }
    }

    private var contextPressure: some View {
        StatisticPanel(title: "Context pressure", icon: "gauge.with.dots.needle.67percent", help: "Peak observed request context divided by the context window reported by Codex. It is independent from the rollout file-size threshold.") {
            HStack(alignment: .firstTextBaseline) {
                Text(stats.peakContextWindow > 0 ? percentage(stats.peakContextRatio) : "Unavailable")
                    .font(.title2.weight(.bold).monospacedDigit())
                Spacer()
                Text("peak").font(.caption).foregroundStyle(.secondary)
            }
            ProgressView(value: min(stats.peakContextRatio, 1))
                .tint(contextColor)
            if stats.peakContextWindow > 0 {
                Text("\(compact(stats.peakContextTokens)) of \(compact(stats.peakContextWindow)) tokens")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            statRow("Compactions", stats.compactions.formatted())
            statRow("Model switches", stats.modelSwitches.formatted())
            statRow("Long-context requests", stats.longContextRequests.formatted())
        }
    }

    private var toolActivity: some View {
        StatisticPanel(title: "Tool activity", icon: "wrench.and.screwdriver.fill", help: "Counts and persisted output sizes from real tool-call records. Failures are counted only when the rollout marks them explicitly.") {
            if toolRows.isEmpty {
                empty("No tool calls recorded", icon: "wrench.and.screwdriver")
            } else {
                ForEach(toolRows.prefix(7)) { tool in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(tool.name).font(.caption.weight(.semibold)).lineLimit(1)
                            Spacer()
                            Text(tool.outputBytes.lillyFileSize).font(.caption.monospacedDigit())
                        }
                        HStack(spacing: 8) {
                            Text("\(tool.calls.formatted()) calls").foregroundStyle(.secondary)
                            if tool.observedFailures > 0 { Text("\(tool.observedFailures) failed").badge(.red) }
                            if tool.repeatedCalls > 0 { Text("\(tool.repeatedCalls) repeated").badge(.orange) }
                        }
                        .font(.caption2)
                    }
                }
            }
        }
    }

    private var fileHotspots: some View {
        StatisticPanel(title: "Explicit file references", icon: "doc.text.magnifyingglass", help: "Paths explicitly present in structured tool calls and patch headers. Lilly does not infer files from arbitrary shell text.") {
            if fileRows.isEmpty {
                empty("No structured file paths recorded", icon: "doc")
            } else {
                ForEach(fileRows.prefix(7)) { file in
                    HStack(spacing: 10) {
                        Image(systemName: "doc").foregroundStyle(.secondary)
                        Text(file.path).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(file.references.formatted()).font(.caption.monospacedDigit().weight(.semibold))
                    }
                }
            }
        }
    }

    private var signals: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Deterministic signals").font(.headline)
            LazyVGrid(columns: [.init(.flexible()), .init(.flexible()), .init(.flexible())], spacing: 10) {
                Signal(title: "Largest request", value: stats.maxRequest.map { compact($0.usage.total) } ?? "Unavailable", detail: "observed tokens", color: .blue)
                Signal(title: "Largest tool output", value: stats.largestToolOutputBytes.lillyFileSize, detail: stats.largestToolName ?? "No tool output", color: .purple)
                Signal(title: "Cache savings", value: stats.hasPricing ? money(stats.cacheSavings) : "Unavailable", detail: "API equivalent", color: .green)
                Signal(title: "Threshold forecast", value: forecast.value, detail: forecast.detail, color: forecast.color)
                Signal(title: "Average first token", value: stats.averageTimeToFirstTokenMS.map(duration) ?? "Unavailable", detail: "for timed turns", color: .orange)
                Signal(title: "Session origin", value: stats.forkedFromID == nil ? "Original" : "Fork", detail: stats.forkedFromID == nil ? "no parent recorded" : "includes inherited history", color: .indigo)
            }
        }
        .padding(16)
        .statisticsSurface()
    }

    private var story: some View {
        StatisticPanel(title: "Session story", icon: "point.3.connected.trianglepath.dotted", help: "A bounded timeline built from explicit model switches, compactions, completed turns, failures, forks, and unusually large persisted tool outputs.") {
            if stats.story.isEmpty {
                empty("No notable events recorded", icon: "timeline.selection")
            } else {
                ForEach(stats.story.suffix(10)) { event in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: event.kind.symbol)
                            .frame(width: 18)
                            .foregroundStyle(event.kind.color)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(event.title).font(.caption.weight(.semibold))
                                Spacer()
                                if let timestamp = event.timestamp {
                                    Text(timestamp, style: .relative).font(.caption2).foregroundStyle(.tertiary)
                                }
                            }
                            Text(event.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var chartPoints: [StatisticsRequestPoint] {
        metric == .cost ? renderedCostPoints : renderedPoints
    }

    private static func compactForDisplay(
        _ source: [StatisticsRequestPoint],
        limit: Int = 256
    ) -> [StatisticsRequestPoint] {
        var points = source
        while points.count > limit {
            var next: [StatisticsRequestPoint] = []
            next.reserveCapacity((points.count + 1) / 2)
            var index = 0
            while index < points.count {
                if index + 1 < points.count {
                    next.append(points[index].merged(with: points[index + 1]))
                } else {
                    next.append(points[index])
                }
                index += 2
            }
            points = next
        }
        return points
    }

    private var modelRows: [StatisticsModelUsage] {
        stats.modelUsage.values.sorted { $0.apiCost == $1.apiCost ? $0.requests > $1.requests : $0.apiCost > $1.apiCost }
    }

    private var toolRows: [StatisticsToolUsage] {
        stats.toolUsage.values.sorted { $0.outputBytes == $1.outputBytes ? $0.calls > $1.calls : $0.outputBytes > $1.outputBytes }
    }

    private var fileRows: [StatisticsFileUsage] {
        stats.fileUsage.values.sorted { $0.references == $1.references ? $0.path < $1.path : $0.references > $1.references }
    }

    private var costLabel: String {
        guard stats.hasPricing else { return "Unavailable" }
        return (stats.hasPartialPricing ? "Partial " : "") + money(stats.apiCost)
    }

    private var costDetail: String {
        stats.hasPartialPricing ? "\(stats.unpricedRequestCount) unpriced requests" : "official API rates"
    }

    private var contextColor: Color {
        stats.peakContextRatio >= 0.9 ? .red : stats.peakContextRatio >= 0.7 ? .orange : .green
    }

    private var forecast: (value: String, detail: String, color: Color) {
        let size = report.sourceSize
        if size >= actionThreshold {
            return ("Exceeded", "by \((size - actionThreshold).lillyFileSize)", .red)
        }
        let growth = stats.recentTurns.compactMap(\.growthBytes).filter { $0 > 0 }.sorted()
        guard growth.count >= 8 else { return ("Unavailable", "need 8 growing turns", .secondary) }
        let remaining = actionThreshold - size
        let lowGrowth = growth[growth.count / 4]
        let highGrowth = growth[(growth.count * 3) / 4]
        let soon = Int(ceil(Double(remaining) / Double(highGrowth)))
        let late = Int(ceil(Double(remaining) / Double(lowGrowth)))
        return ("\(soon)–\(late) turns", "recent observed growth", .orange)
    }

    @ViewBuilder
    private func chartAnnotation(_ point: StatisticsRequestPoint) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(metric.display(point)).font(.caption.weight(.bold).monospacedDigit())
            Text(point.model).font(.caption2).foregroundStyle(.secondary)
            Text("\(point.requestCount) request\(point.requestCount == 1 ? "" : "s")")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func statRow(_ label: String, _ value: String) -> some View {
        HStack { Text(label).foregroundStyle(.secondary); Spacer(); Text(value).monospacedDigit() }
            .font(.caption)
    }

    private func empty(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 48)
    }

    private func compact(_ value: Int64) -> String {
        value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
    }

    private func percentage(_ value: Double?) -> String {
        guard let value else { return "Unavailable" }
        return value.formatted(.percent.precision(.fractionLength(0...1)))
    }

    private func money(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(value < 10 ? 3 : 2)))
    }

    private func duration(_ milliseconds: Int64) -> String {
        let seconds = Double(milliseconds) / 1_000
        if seconds < 60 { return "\(seconds.formatted(.number.precision(.fractionLength(0...1))))s" }
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
    }
}

func nearestStatisticsPoint(
    to sequence: Int,
    in points: [StatisticsRequestPoint]
) -> StatisticsRequestPoint? {
    guard !points.isEmpty else { return nil }
    var lower = 0
    var upper = points.count
    while lower < upper {
        let middle = (lower + upper) / 2
        if points[middle].lastSequence < sequence { lower = middle + 1 } else { upper = middle }
    }
    guard lower < points.count else { return points.last }
    guard lower > 0 else { return points[lower] }
    let before = points[lower - 1]
    let after = points[lower]
    return sequence - before.lastSequence <= after.lastSequence - sequence ? before : after
}

private enum Metric: String, CaseIterable, Identifiable {
    case context = "Context"
    case tokens = "Tokens"
    case cost = "Cost"
    case file = "File growth"
    var id: Self { self }
    var color: Color { switch self { case .context: .purple; case .tokens: .blue; case .cost: .green; case .file: .orange } }
    var subtitle: String { switch self { case .context: "Peak request context pressure"; case .tokens: "Observed tokens per request bucket"; case .cost: "API-equivalent cost per request bucket"; case .file: "Persisted rollout size over time" } }
    func value(_ point: StatisticsRequestPoint) -> Double { switch self { case .context: point.peakContextRatio * 100; case .tokens: Double(point.usage.total); case .cost: point.apiCost ?? 0; case .file: Double(point.sourceBytes) } }
    func display(_ point: StatisticsRequestPoint) -> String { switch self { case .context: return value(point).formatted(.number.precision(.fractionLength(1))) + "%"; case .tokens: return point.usage.total.formatted(); case .cost: return (point.apiCost ?? 0).formatted(.currency(code: "USD")); case .file: return point.sourceBytes.lillyFileSize } }
    func axisLabel(_ value: Double) -> String { switch self { case .context: return "\(Int(value))%"; case .tokens: return Int64(value).formatted(.number.notation(.compactName)); case .cost: return value.formatted(.currency(code: "USD").precision(.fractionLength(0...2))); case .file: return Int64(value).lillyFileSize } }
}

private struct KPI: View {
    let title: String, value: String, detail: String, icon: String
    let tint: Color
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.headline).foregroundStyle(tint).frame(width: 28, height: 28).background(tint.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
                Text(detail).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StatisticPanel<Content: View>: View {
    let title: String, icon: String, help: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(.tint)
                Text(title).font(.headline)
                LillyInfoTooltipButton(text: help)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .statisticsSurface()
    }
}

private struct Signal: View {
    @Environment(\.colorScheme) private var colorScheme
    let title, value, detail: String
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
            Text(detail).font(.caption2).foregroundStyle(.secondary.opacity(0.78)).lineLimit(1)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(
            color.opacity(colorScheme == .dark ? 0.18 : 0.12),
            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(color.opacity(colorScheme == .dark ? 0.30 : 0.22), lineWidth: 0.75)
        }
    }
}

private extension View {
    func statisticsSurface() -> some View {
        background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.separator.opacity(0.35), lineWidth: 0.5) }
    }

    func badge(_ color: Color) -> some View {
        padding(.horizontal, 6).padding(.vertical, 2).background(color.opacity(0.12), in: Capsule()).foregroundStyle(color)
    }
}

private extension StatisticsStoryEvent.Kind {
    var symbol: String { switch self { case .model: "cpu"; case .compaction: "arrow.trianglehead.2.clockwise.rotate.90"; case .failure: "exclamationmark.triangle.fill"; case .largeOutput: "externaldrive.badge.exclamationmark"; case .turn: "checkmark.circle.fill"; case .fork: "arrow.triangle.branch" } }
    var color: Color { switch self { case .model: .blue; case .compaction: .purple; case .failure: .red; case .largeOutput: .orange; case .turn: .green; case .fork: .indigo } }
}
