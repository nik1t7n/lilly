import Charts
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationTitle("Lilly")
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 280)
        } content: {
            SessionDashboard()
                .navigationTitle("Codex Sessions")
                .navigationSplitViewColumnWidth(min: 580, ideal: 660, max: 800)
        } detail: {
            if let session = model.selectedSession {
                SessionDetail(session: session)
                    .navigationSplitViewColumnWidth(min: 400, ideal: 500, max: 640)
            } else {
                EmptySessionInspectorView()
            }
        }
        .frame(minWidth: 1140, minHeight: 700)
    }
}

// MARK: - Sidebar

private struct SidebarView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $model.scope) {
                Section {
                    SidebarRow(
                        title: "Active",
                        icon: SessionScope.active.symbol,
                        count: activeCount,
                        badgeColor: .blue,
                        tag: SessionScope.active
                    )
                    SidebarRow(
                        title: "Attention Required",
                        icon: SessionScope.attention.symbol,
                        count: model.attentionSessions.count,
                        badgeColor: model.attentionSessions.isEmpty ? .secondary : .orange,
                        tag: SessionScope.attention
                    )
                    SidebarRow(
                        title: "Archive",
                        icon: SessionScope.archive.symbol,
                        count: archiveCount,
                        badgeColor: .secondary,
                        tag: SessionScope.archive
                    )
                } header: {
                    Text("Sessions")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
            }
            .listStyle(.sidebar)

            Spacer(minLength: 8)
            Divider()

            // Server status & settings footer
            VStack(spacing: 10) {
                HStack(spacing: 9) {
                    Circle()
                        .fill(model.connectionState == .connected ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                        .shadow(color: (model.connectionState == .connected ? Color.green : Color.orange).opacity(0.5), radius: 3)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.connectionState.label)
                            .font(.caption.weight(.semibold))
                        Text(model.account.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    Button {
                        openSettings()
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(6)
                            .background(.quaternary.opacity(0.5), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Settings (⌘,)")
                    .accessibilityLabel("Settings")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(.separator.opacity(0.3), lineWidth: 0.5)
                }
            }
            .padding(10)
        }
    }

    private var activeCount: Int {
        model.sessions.lazy.filter { !$0.archived }.count
    }

    private var archiveCount: Int {
        model.sessions.lazy.filter { $0.archived }.count
    }
}

private struct SidebarRow: View {
    let title: String
    let icon: String
    let count: Int
    let badgeColor: Color
    let tag: SessionScope

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(badgeColor)
                .frame(width: 20)

            Text(title)
                .font(.callout.weight(.medium))

            Spacer()

            if count > 0 {
                Text("\(count)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(badgeColor.opacity(0.15), in: Capsule())
                    .foregroundStyle(badgeColor)
            }
        }
        .tag(tag)
        .padding(.vertical, 2)
    }
}

// MARK: - Session Dashboard

private struct SessionDashboard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let visibleSessions = model.visibleSessions

        VStack(spacing: 16) {
            // Attention Hero Banner if critical sessions exist
            if let criticalSession = model.attentionSessions.max(by: { ($0.fileSize ?? 0) < ($1.fileSize ?? 0) }),
               model.scope != .archive {
                AttentionHeroBanner(session: criticalSession)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else {
                SessionMonitoringHeader()
                    .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.attentionSessions.count)
            }

            if let error = model.errorMessage {
                ErrorBanner(message: error) { model.errorMessage = nil }
            }

            // Unified Toolbar: Search + Project Filter Chips + Sort Pills
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    // Search bar
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                        TextField("Search session, project or code...", text: $model.searchInput)
                            .textFieldStyle(.plain)
                            .font(.callout)
                        if !model.searchInput.isEmpty {
                            Button { model.searchInput = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear search")
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(.separator.opacity(0.3), lineWidth: 0.5)
                    }

                    Spacer(minLength: 0)

                    // Sort Segmented Picker
                    Picker("Sort", selection: $model.sessionSort) {
                        ForEach(SessionSort.allCases) { sort in
                            Text(sort.title).tag(sort)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                    .accessibilityLabel("Sort sessions")
                }

                // Horizontal Project Filter Chips
                if !model.projects.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ProjectChip(title: "All Projects", isSelected: model.projectFilter.isEmpty) {
                                model.projectFilter = ""
                            }

                            ForEach(model.projects, id: \.self) { proj in
                                ProjectChip(title: proj, isSelected: model.projectFilter == proj) {
                                    model.projectFilter = proj
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            // Main Session List / Stream
            VStack(spacing: 0) {
                SessionRowHeader()

                Divider()

                if visibleSessions.isEmpty {
                    ContentUnavailableView(
                        "No matching sessions",
                        systemImage: "magnifyingglass",
                        description: Text("Try adjusting search terms, project chips, or filters.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.vertical, 40)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(visibleSessions, id: \.id) { session in
                                SessionCardRow(
                                    session: session,
                                    severity: model.severity(for: session),
                                    actionThreshold: model.actionBytes,
                                    isSelected: model.selectedSessionID == session.id
                                )
                                .onTapGesture {
                                    model.selectedSessionID = session.id
                                }
                            }
                        }
                        .padding(8)
                    }
                }
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(.separator.opacity(0.4), lineWidth: 0.5)
            }

            // Footer Pagination & Monitoring Pulse
            HStack(spacing: 12) {
                Text(model.pageRange)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Spacer()

                HStack(spacing: 8) {
                    Button { model.previousPage() } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(model.currentPage == 0)

                    Text("Page \((model.currentPage + 1).formatted()) / \(model.pageCount.formatted())")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)

                    Button { model.nextPage() } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(model.currentPage + 1 >= model.pageCount)
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 4)

            // Status Bar
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(model.monitoringPaused ? Color.orange : Color.green)
                        .frame(width: 6, height: 6)
                    Text(model.monitoringPaused ? "Monitoring paused" : "Watching Codex sessions live")
                }
                Spacer()
                Text("\(model.completedTransfers.formatted()) handoffs completed · Updated \(Date.now.lillyRelative)")
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 4)
        }
        .padding(20)
    }
}

// MARK: - Hero Attention Banner

private struct AttentionHeroBanner: View {
    @EnvironmentObject private var model: AppModel
    let session: CodexSession

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            ZStack {
                Circle()
                    .fill(Color.orange.opacity(0.18))
                    .frame(width: 44, height: 44)
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("CRITICAL SESSION SIZE")
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(.orange)

                    Text("· \(session.projectName)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Text(session.title)
                    .font(.headline)
                    .lineLimit(1)

                HStack(spacing: 12) {
                    Label(session.fileSize?.lillyFileSize ?? "—", systemImage: "internaldrive")
                    Text("Threshold: \(model.actionMegabytes.formatted()) MB")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            Button {
                model.selectedSessionID = session.id
                Task { await model.scan(session) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                    Text("Prepare Handoff")
                }
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.orange, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .shadow(color: Color.orange.opacity(0.3), radius: 4, y: 2)
        }
        .padding(16)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.orange.opacity(0.3), lineWidth: 1)
        }
    }
}

// MARK: - Project Chip Filter

private struct ProjectChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.12), in: Capsule())
                .foregroundStyle(isSelected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Session List Row Card

private struct SessionRowHeader: View {
    var body: some View {
        HStack(spacing: 16) {
            Text("Session & Project").frame(maxWidth: .infinity, alignment: .leading)
            Text("Capacity").frame(width: 120, alignment: .leading)
            Text("Size").frame(width: 75, alignment: .trailing)
            Text("Updated").frame(width: 80, alignment: .trailing)
            Text("Status").frame(width: 110, alignment: .center)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }
}

private struct SessionCardRow: View {
    @EnvironmentObject private var model: AppModel
    let session: CodexSession
    let severity: SessionSeverity
    let actionThreshold: Int64
    let isSelected: Bool

    @State private var isHovering = false

    private var capacityRatio: Double {
        guard let bytes = session.fileSize, actionThreshold > 0 else { return 0 }
        return min(Double(bytes) / Double(actionThreshold), 1.2)
    }

    var body: some View {
        HStack(spacing: 16) {
            // Title & Project
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(session.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .foregroundStyle(isSelected ? .primary : .primary)

                    Text(session.projectName)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .foregroundStyle(.secondary)
                }

                if !session.preview.isEmpty {
                    Text(session.preview)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Capacity Progress Gauge
            VStack(alignment: .leading, spacing: 3) {
                ProgressView(value: min(capacityRatio, 1.0))
                    .tint(statusColor)
                    .frame(height: 5)
                HStack {
                    Text("\(Int(min(capacityRatio, 1.0) * 100))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Spacer()
                    if capacityRatio >= 1.0 {
                        Text("OVER THRESHOLD")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.red)
                    }
                }
            }
            .frame(width: 120, alignment: .leading)

            // File Size
            Text(session.fileSize?.lillyFileSize ?? "—")
                .font(.callout.monospacedDigit().weight(.medium))
                .frame(width: 75, alignment: .trailing)

            // Updated time
            Text(session.updatedAt.lillyRelative)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .trailing)

            // Status Badge / Quick Action Hover Button
            ZStack {
                if isHovering && severity >= .warning {
                    Button {
                        model.selectedSessionID = session.id
                        Task { await model.scan(session) }
                    } label: {
                        Text("Handoff")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(statusColor, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
                } else {
                    Label(severity == .action ? "Critical" : severity.title, systemImage: severity.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(statusColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(statusColor.opacity(0.12), in: Capsule())
                }
            }
            .frame(width: 110, alignment: .center)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isSelected ? Color.accentColor.opacity(0.6) : .clear, lineWidth: 1.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .animation(.easeOut(duration: 0.15), value: isSelected)
    }

    private var statusColor: Color {
        switch severity {
        case .action: .red
        case .warning: .orange
        case .normal: .green
        case .missing: .secondary
        }
    }

    private var rowBackground: Color {
        if isSelected { return Color.accentColor.opacity(0.12) }
        if isHovering { return Color.primary.opacity(0.05) }
        return Color.clear
    }
}

// MARK: - Monitoring Header fallback

private struct SessionMonitoringHeader: View {
    @EnvironmentObject private var model: AppModel

    private var activeCount: Int {
        model.sessions.lazy.filter { !$0.archived }.count
    }

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(model.connectionState == .connected ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text("CODEX SESSION MONITOR")
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(activeCount.formatted())
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("active sessions tracking")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            HStack(spacing: 24) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(model.attentionSessions.count.formatted())
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(model.attentionSessions.isEmpty ? Color.secondary : Color.orange)
                    Text("Need Attention")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Divider().frame(height: 32)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(model.totalActiveBytes.lillyFileSize)
                        .font(.title2.weight(.bold).monospacedDigit())
                    Text("Total Storage")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(.separator.opacity(0.4), lineWidth: 0.5)
        }
    }
}

// MARK: - Session Detail Inspector Studio

private struct EmptySessionInspectorView: View {
    var body: some View {
        ContentUnavailableView(
            "Select a Session",
            systemImage: "sidebar.right",
            description: Text("Choose a session from the list to view size history, analyze context breakdown, and trigger safe handoffs.")
        )
    }
}

private struct SessionDetail: View {
    @EnvironmentObject private var model: AppModel
    let session: CodexSession

    @State private var inspectorTab: InspectorTab = .overview

    private enum InspectorTab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case analysis = "Context Breakdown"
        case handoff = "Handoff Studio"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header Inspector Card
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.title)
                            .font(.title3.weight(.bold))
                            .lineLimit(2)
                        Text(session.cwd)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }

                    Spacer()

                    let severity = model.severity(for: session)
                    Label(severity == .action ? "Critical Handoff" : severity.title, systemImage: severity.symbol)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(severity == .action ? .red : severity == .warning ? .orange : .green)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background((severity == .action ? Color.red : severity == .warning ? Color.orange : Color.green).opacity(0.12), in: Capsule())
                }

                // Tab Switcher
                Picker("Inspector Tab", selection: $inspectorTab) {
                    ForEach(InspectorTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
            }
            .padding(18)
            .background(.regularMaterial)

            Divider()

            // Scrollable Content per Tab
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch inspectorTab {
                    case .overview:
                        overviewTabContent
                    case .analysis:
                        analysisTabContent
                    case .handoff:
                        handoffTabContent
                    }
                }
                .padding(20)
            }
        }
        .navigationTitle(session.projectName)
    }

    // MARK: Overview Tab
    @ViewBuilder
    private var overviewTabContent: some View {
        let severity = model.severity(for: session)

        SessionHealthSummary(
            session: session,
            severity: severity,
            actionThreshold: model.actionBytes
        )

        // 7-day size growth chart with threshold line
        let history = model.history(for: session.id)
        if history.count > 1 {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("7-Day Size Growth Timeline")
                        .font(.headline)
                    Spacer()
                    if let hourly = model.hourlyGrowth(for: session) {
                        Text("+\(hourly.lillyFileSize) / hour")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }

                Chart {
                    ForEach(history) { point in
                        AreaMark(
                            x: .value("Time", point.recordedAt),
                            y: .value("Size", point.bytes)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color.accentColor.opacity(0.35), Color.accentColor.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("Time", point.recordedAt),
                            y: .value("Size", point.bytes)
                        )
                        .foregroundStyle(Color.accentColor)
                        .symbol(Circle())
                    }

                    RuleMark(y: .value("Threshold", model.actionBytes))
                        .foregroundStyle(Color.red.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .annotation(position: .top, alignment: .trailing) {
                            Text("Handoff Limit")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.red)
                        }
                }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let bytes = value.as(Int64.self) {
                                Text(bytes.lillyFileSize).font(.caption2)
                            }
                        }
                    }
                }
                .frame(height: 160)
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(.separator.opacity(0.4), lineWidth: 0.5)
            }
        }

        // Preview snippet
        if shouldShowPreview {
            VStack(alignment: .leading, spacing: 6) {
                Text("Session Initial Prompt")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.tertiary)
                Text(session.preview)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(6)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        // Prepare Handoff Action CTA
        Button {
            Task { await model.scan(session) }
        } label: {
            HStack {
                Image(systemName: "sparkles")
                Text("Scan & Analyze Session Context")
                    .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(severity < .warning || model.scanProgress != nil)
    }

    // MARK: Analysis Tab
    @ViewBuilder
    private var analysisTabContent: some View {
        if let progress = model.scanProgress {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: progress)
                Text("Analyzing JSONL records: \(model.scanRecords.formatted())")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }

        if let report = model.scanReport, report.sourcePath == session.rolloutPath {
            ScanSummary(report: report)

            if model.handoffPhase != .idle && model.handoffPhase != .ready {
                HandoffProgressCard(
                    phase: model.handoffPhase,
                    current: model.handoffCurrent,
                    total: model.handoffTotal
                )
            } else {
                Button {
                    Task { await model.generateHandoff(for: session) }
                } label: {
                    HStack {
                        Image(systemName: "doc.badge.gearshape")
                        Text("Build & Verify Handoff Document")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        } else {
            ContentUnavailableView(
                "No Context Scan Yet",
                systemImage: "doc.text.magnifyingglass",
                description: Text("Click 'Scan & Analyze Session Context' on the Overview tab to inspect telemetry vs messages.")
            )
        }
    }

    // MARK: Handoff Tab
    @ViewBuilder
    private var handoffTabContent: some View {
        if model.handoffPhase == .ready, !model.handoffMarkdown.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Verified Context Handoff")
                        .font(.headline)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(model.handoffMarkdown, forType: .string)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                }

                TextEditor(text: $model.handoffMarkdown)
                    .font(.body.monospaced())
                    .frame(minHeight: 260)
                    .padding(6)
                    .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.separator))

                Text("Current Active Goal / Task")
                    .font(.headline)

                TextEditor(text: $model.currentTask)
                    .frame(minHeight: 80)
                    .padding(6)
                    .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.separator))

                if model.rolloverPhase == .idle {
                    Button {
                        Task { await model.createNewSession(from: session) }
                    } label: {
                        HStack {
                            Image(systemName: "plus.square.on.square")
                            Text("Create New Clean Codex Session")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .controlSize(.large)
                } else if model.rolloverPhase != .ready {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(model.rolloverPhase.rawValue)
                            .font(.callout.weight(.medium))
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }

        if let receipt = model.rolloverReceipt {
            VStack(alignment: .leading, spacing: 12) {
                Label("New Clean Session Created!", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.green)

                LabeledContent("Thread ID", value: receipt.newThreadID)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)

                Button {
                    guard let url = URL(string: "codex://threads/\(receipt.newThreadID)") else { return }
                    NSWorkspace.shared.open(url)
                } label: {
                    HStack {
                        Image(systemName: "arrow.up.forward.app")
                        Text("Open in Codex App")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Label("Original session is safely untouched.", systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .background(.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(.green.opacity(0.3), lineWidth: 1)
            }
        }

        if model.handoffPhase != .ready && model.rolloverReceipt == nil {
            ContentUnavailableView(
                "Handoff Draft Not Ready",
                systemImage: "doc.badge.gearshape",
                description: Text("Build and verify a handoff document in the Context Breakdown tab first.")
            )
        }
    }

    private var shouldShowPreview: Bool {
        let title = session.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let preview = session.preview.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !preview.isEmpty else { return false }
        return String(title.prefix(100)) != String(preview.prefix(100))
    }
}

// MARK: - Additional Supporting Views

private struct ErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.red)
                .font(.title3)

            VStack(alignment: .leading, spacing: 3) {
                Text(message.hasPrefix("Handoff verification failed") ? "Handoff needs correction" : "Lilly needs attention")
                    .font(.callout.weight(.semibold))
                Text(message.replacingOccurrences(of: "Handoff verification failed: ", with: ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 8)

            Button(action: dismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Dismiss")
        }
        .padding(12)
        .background(.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(.red.opacity(0.18), lineWidth: 0.5)
        }
        .help(message)
    }
}

private struct SessionHealthSummary: View {
    let session: CodexSession
    let severity: SessionSeverity
    let actionThreshold: Int64

    private var statusColor: Color {
        switch severity {
        case .normal: .green
        case .warning: .orange
        case .action: .red
        case .missing: .secondary
        }
    }

    private var thresholdRatio: Double? {
        guard let size = session.fileSize, actionThreshold > 0 else { return nil }
        return Double(size) / Double(actionThreshold)
    }

    private var thresholdSummary: String {
        guard let ratio = thresholdRatio else { return "Session file unavailable" }
        if ratio >= 1 {
            return "\(ratio.formatted(.number.precision(.fractionLength(1))))× the handoff threshold"
        }
        return "\((ratio * 100).formatted(.number.precision(.fractionLength(0))))% of the handoff threshold"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SESSION SIZE")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .tracking(0.7)
                    Text(session.fileSize?.lillyFileSize ?? "Unavailable")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }

                Spacer(minLength: 8)

                Label(severity.title, systemImage: severity.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(statusColor.opacity(0.12), in: Capsule())
            }

            if let ratio = thresholdRatio {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: min(ratio, 1))
                        .tint(statusColor)
                    HStack {
                        Text(thresholdSummary)
                        Spacer()
                        Text(actionThreshold.lillyFileSize)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            } else {
                Text(thresholdSummary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Divider()

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible())],
                alignment: .leading,
                spacing: 14
            ) {
                SessionMetadata(symbol: "cpu", label: "Model", value: session.model ?? "Not specified")
                SessionMetadata(symbol: "dial.medium", label: "Reasoning", value: session.reasoningEffort ?? "Not specified")
                SessionMetadata(symbol: "number", label: "Tokens", value: session.tokensUsed.formatted())
                SessionMetadata(symbol: "clock", label: "Last activity", value: session.updatedAt.lillyRelative)
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(.separator.opacity(0.4), lineWidth: 0.5)
        }
    }
}

private struct SessionMetadata: View {
    let symbol: String
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbol)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ScanSummary: View {
    let report: SessionScanReport

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("ANALYSIS COMPLETE", systemImage: "checkmark.circle.fill")
                        .font(.caption2.weight(.bold))
                        .tracking(0.6)
                        .foregroundStyle(.green)
                    Text("Context Composition")
                        .font(.title3.weight(.bold))
                    Text("Lilly keeps the useful evidence and removes repeated technical history.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(report.totalRecords.formatted())
                        .font(.headline.monospacedDigit())
                    Text("records")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 0) {
                AnalysisMetric(value: report.messages.count.formatted(), label: "Messages", symbol: "text.bubble")
                Divider().frame(height: 36).padding(.horizontal, 14)
                AnalysisMetric(value: report.tools.count.formatted(), label: "Tool events", symbol: "wrench.and.screwdriver")
                Divider().frame(height: 36).padding(.horizontal, 14)
                AnalysisMetric(value: report.redactions.formatted(), label: "Secrets hidden", symbol: "eye.slash")
            }

            VStack(spacing: 12) {
                ForEach(report.categories.prefix(6)) { category in
                    StorageCategoryRow(category: category, totalBytes: report.sourceSize)
                }
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(.separator.opacity(0.4), lineWidth: 0.5)
        }
    }
}

private struct AnalysisMetric: View {
    let value: String
    let label: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(label, systemImage: symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StorageCategoryRow: View {
    let category: SessionScanReport.Category
    let totalBytes: Int64

    private var fraction: Double {
        min(Double(category.bytes) / Double(max(totalBytes, 1)), 1)
    }

    private var title: String {
        switch category.name {
        case "compacted": "Repeated compacted history"
        case "response_item/custom_tool_call_output": "Tool output"
        case "response_item/function_call_output": "Function output"
        case "response_item/reasoning": "Model reasoning"
        case "response_item/message": "Conversation messages"
        case "response_item/custom_tool_call": "Tool requests"
        default: category.name.replacingOccurrences(of: "_", with: " ")
        }
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                Text(title).lineLimit(1).font(.callout)
                Spacer()
                Text(category.bytes.lillyFileSize)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: fraction)
                .tint(.accentColor)
        }
    }
}

private struct HandoffProgressCard: View {
    let phase: HandoffPhase
    let current: Int
    let total: Int

    private var step: Int {
        return switch phase {
        case .idle, .preparing: 0
        case .summarizing: 1
        case .synthesizing: 2
        case .verifying, .repairing: 3
        case .saving, .ready: 4
        }
    }

    private var detail: String {
        if phase == .summarizing, total > 1 {
            return "Evidence batch \(current) of \(total)"
        }
        return switch phase {
        case .preparing: "Selecting high-signal evidence"
        case .synthesizing: "Composing one coherent handoff"
        case .verifying: "Checking claims against the repository"
        case .repairing: "Correcting discrepancies found by verifier"
        case .saving: "Saving verified handoff"
        default: phase.rawValue
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(.tint.opacity(0.12)).frame(width: 36, height: 36)
                    ProgressView().controlSize(.small)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Building Context Handoff")
                        .font(.headline)
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if phase == .summarizing, total > 1 {
                    Text("\(current) / \(total)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 6) {
                ForEach(Array(["Prepare", "Compress", "Compose", "Verify"].enumerated()), id: \.offset) { index, title in
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule()
                            .fill(index <= step ? Color.accentColor : Color.secondary.opacity(0.2))
                            .frame(height: 4)
                        Text(title)
                            .font(.caption2.weight(index == step ? .bold : .regular))
                            .foregroundStyle(index <= step ? .primary : .tertiary)
                    }
                }
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(.separator.opacity(0.4), lineWidth: 0.5)
        }
    }
}

// MARK: - MenuBar & Settings View

struct MenuBarView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let session = model.largestActiveSession {
                Text(session.title).font(.headline).lineLimit(1)
                Label(session.fileSize?.lillyFileSize ?? "File missing", systemImage: model.severity(for: session).symbol)
                if let growth = model.hourlyGrowth(for: session) {
                    Text("+\(growth.lillyFileSize) in the last hour")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(session.projectName).font(.caption).foregroundStyle(.secondary)
            } else {
                ContentUnavailableView("No sessions", systemImage: "bubble.left.and.exclamationmark.bubble.right")
            }

            Divider()

            Button("Open Lilly Window") { openWindow(id: "main") }

            if let session = model.largestActiveSession, model.severity(for: session) == .action {
                Button("Prepare handoff") {
                    model.selectedSessionID = session.id
                    openWindow(id: "main")
                }
            }

            Button("Refresh") { Task { await model.refresh() } }

            Button(model.monitoringPaused ? "Resume monitoring" : "Pause monitoring") {
                model.setMonitoringPaused(!model.monitoringPaused)
            }

            SettingsLink { Text("Settings…") }

            Divider()

            Button("Quit") { NSApplication.shared.terminate(nil) }
        }
        .padding(14)
        .frame(width: 300)
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $model.appearance) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Text(appearance.title).tag(appearance)
                    }
                }
                .pickerStyle(.segmented)
                Text("System follows your Mac appearance automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Thresholds") {
                HStack {
                    Text("Warn at")
                    Spacer()
                    TextField("MB", value: $model.warningMegabytes, format: .number)
                        .frame(width: 80)
                    Text("MB")
                }
                HStack {
                    Text("Recommend handoff at")
                    Spacer()
                    TextField("MB", value: $model.actionMegabytes, format: .number)
                        .frame(width: 80)
                    Text("MB")
                }
                Text("The handoff threshold must stay above the warning threshold.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Handoff") {
                Picker("Analysis model", selection: Binding(
                    get: { model.analysisModel },
                    set: { model.selectAnalysisModel($0) }
                )) {
                    ForEach(model.availableModels) { option in
                        Text(option.displayName).tag(option.id)
                    }
                }
                .disabled(model.availableModels.isEmpty)

                Picker("Reasoning effort", selection: $model.analysisReasoningEffort) {
                    ForEach(model.availableReasoningEfforts) { effort in
                        Text(effort.id.capitalized).tag(effort.id)
                    }
                }
                .disabled(model.availableReasoningEfforts.isEmpty)

                if let selected = model.selectedAnalysisModel {
                    Text(selected.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Run diagnostics to load the models available to this Codex account.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Stepper(value: $model.handoffTokenLimit, in: 5_000...40_000, step: 5_000) {
                    LabeledContent("Maximum length", value: "\(model.handoffTokenLimit.formatted()) tokens")
                }
                Text("Lilly targets this ceiling after deterministic cleanup.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Codex") {
                LabeledContent("Status", value: model.connectionState.label)
                LabeledContent("Account", value: model.account.detail)
                LabeledContent("CODEX_HOME") {
                    Text(model.codexHomePath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                HStack {
                    Button("Choose folder…") { chooseCodexHome() }
                    Button("Use detected folder") { Task { await model.setCodexHome(nil) } }
                    Spacer()
                    Button("Run diagnostics") { Task { await model.runDiagnostics() } }
                }

                if !model.diagnosticResult.isEmpty {
                    Text(model.diagnosticResult)
                        .font(.caption)
                        .foregroundStyle(model.diagnosticResult.hasPrefix("Connection") ? .green : .secondary)
                }
            }

            Section("System") {
                Picker("Sessions per page", selection: $model.pageSize) {
                    ForEach([25, 50, 100, 200], id: \.self) { Text($0.formatted()).tag($0) }
                }

                Toggle("Notifications", isOn: $model.notificationsEnabled)
                Toggle("Pause automatic monitoring", isOn: Binding(
                    get: { model.monitoringPaused },
                    set: { model.setMonitoringPaused($0) }
                ))
                Toggle("Launch Lilly at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))

                Button("Show Lilly data in Finder") {
                    let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("Lilly", isDirectory: true)
                    NSWorkspace.shared.activateFileViewerSelecting([root])
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.warningMegabytes) { model.validateThresholds() }
        .onChange(of: model.actionMegabytes) { model.validateThresholds() }
        .padding()
        .frame(width: 560, height: 650)
    }

    private func chooseCodexHome() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use this folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.setCodexHome(url.path) }
    }
}
