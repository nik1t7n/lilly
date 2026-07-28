import Charts
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        SessionDashboard()
            .frame(minWidth: 960, minHeight: 680)
            .sheet(item: $model.selectedSession) { session in
                SessionDetailModal(session: session)
            }
    }
}

// MARK: - Session Dashboard

private struct SessionDashboard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let visibleSessions = model.visibleSessions

        VStack(spacing: 14) {
            // Header Bar: Single-line Codex Status + Settings
            HStack(spacing: 12) {
                // Connection Status (Single line)
                HStack(spacing: 6) {
                    Circle()
                        .fill(model.connectionState == .connected ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                        .shadow(color: (model.connectionState == .connected ? Color.green : Color.orange).opacity(0.4), radius: 3)

                    Text(model.connectionState == .connected ? "Codex connected" : model.connectionState.label)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.quaternary.opacity(0.4), in: Capsule())

                Spacer()

                // Settings Button with interactive hover rotation (⌘,)
                SettingsIconButton {
                    openSettings()
                }
            }

            // Attention Hero Banner if critical sessions exist
            if let criticalSession = model.attentionSessions.max(by: { ($0.fileSize ?? 0) < ($1.fileSize ?? 0) }) {
                AttentionHeroBanner(session: criticalSession)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else {
                SessionMonitoringHeader()
                    .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.attentionSessions.count)
            }

            if let error = model.errorMessage {
                ErrorBanner(message: error) { model.errorMessage = nil }
            }

            // Controls Bar: Search + Scope Status + Project Filter + Sort
            HStack(spacing: 8) {
                // Search field
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                    TextField("Search sessions or code...", text: $model.searchInput)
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
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(.separator.opacity(0.3), lineWidth: 0.5)
                }

                // Scope Status Dropdown Filter
                Picker("Scope", selection: $model.scope) {
                    Text("Active (\(activeCount))").tag(SessionScope.active)
                    Text("Attention (\(model.attentionSessions.count))").tag(SessionScope.attention)
                    Text("Archive (\(archiveCount))").tag(SessionScope.archive)
                }
                .labelsHidden()
                .frame(width: 125)
                .accessibilityLabel("Status filter")

                // Project Dropdown Filter
                Picker("Project", selection: $model.projectFilter) {
                    Text("All Projects").tag("")
                    ForEach(model.projects, id: \.self) { proj in
                        Text(proj).tag(proj)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 135)
                .accessibilityLabel("Project filter")

                // Sort Dropdown Filter
                Picker("Sort", selection: $model.sessionSort) {
                    ForEach(SessionSort.allCases) { sort in
                        Text(sort.title).tag(sort)
                    }
                }
                .labelsHidden()
                .frame(width: 100)
                .accessibilityLabel("Sort sessions")
            }

            // Main Table View
            VStack(spacing: 0) {
                SessionRowHeader()

                Divider()

                if visibleSessions.isEmpty {
                    ContentUnavailableView(
                        "No matching sessions",
                        systemImage: "magnifyingglass",
                        description: Text("Try adjusting search or project filters.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.vertical, 36)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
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
                        .padding(6)
                    }
                }
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(.separator.opacity(0.4), lineWidth: 0.5)
            }

            // Pagination Controls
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

                    Text("Page \((model.currentPage + 1).formatted()) of \(model.pageCount.formatted())")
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

            // Live status footer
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
        .padding(18)
    }

    private var activeCount: Int {
        model.sessions.lazy.filter { !$0.archived }.count
    }

    private var archiveCount: Int {
        model.sessions.lazy.filter { $0.archived }.count
    }
}


// MARK: - Hero Attention Banner

private struct AttentionHeroBanner: View {
    @EnvironmentObject private var model: AppModel
    let session: CodexSession

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.orange.opacity(0.18))
                    .frame(width: 38, height: 38)
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("CRITICAL SESSION SIZE")
                        .font(.caption2.weight(.bold))
                        .tracking(0.7)
                        .foregroundStyle(.orange)

                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    Text(session.projectName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Text(session.title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)

                HStack(spacing: 10) {
                    Label(session.fileSize?.lillyFileSize ?? "—", systemImage: "internaldrive")
                    Text("Threshold: \(model.actionMegabytes.formatted()) MB")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 10)

            AttentionHeroActionButton {
                model.selectedSessionID = session.id
                Task { await model.scan(session) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.orange.opacity(0.25), lineWidth: 1)
        }
    }
}

// MARK: - Table Rows & Headers

private struct SessionRowHeader: View {
    var body: some View {
        HStack(spacing: 14) {
            Text("Session & Project")
                .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)

            Text("Capacity")
                .frame(width: 110, alignment: .leading)

            Text("Size")
                .frame(width: 75, alignment: .trailing)

            Text("Updated")
                .frame(width: 80, alignment: .trailing)

            Text("Status")
                .frame(width: 90, alignment: .center)
        }
        .font(.caption2.weight(.bold))
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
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
        HStack(spacing: 14) {
            // Column 1: Title + Project Badge + Optional Preview
            VStack(alignment: .leading, spacing: 3) {
                Text(session.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)

                HStack(spacing: 6) {
                    Text(session.projectName)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.secondary.opacity(0.12), in: Capsule())
                        .foregroundStyle(.secondary)

                    if !session.preview.isEmpty && session.preview.lowercased() != session.title.lowercased() {
                        Text(session.preview)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)

            // Column 2: Capacity Gauge
            VStack(alignment: .leading, spacing: 3) {
                ProgressView(value: min(capacityRatio, 1.0))
                    .tint(statusColor)
                    .frame(height: 4)

                HStack {
                    Text("\(Int(min(capacityRatio, 1.0) * 100))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Spacer()
                    if capacityRatio >= 1.0 {
                        Text("OVER THRESHOLD")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(.red)
                    }
                }
            }
            .frame(width: 110, alignment: .leading)

            // Column 3: File Size
            Text(session.fileSize?.lillyFileSize ?? "—")
                .font(.callout.monospacedDigit().weight(.semibold))
                .lineLimit(1)
                .frame(width: 75, alignment: .trailing)

            // Column 4: Updated Time
            Text(session.updatedAt.lillyRelative)
                .font(.caption)
                .lineLimit(1)
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .trailing)

            // Column 5: Status Badge / Hover Quick Action
            ZStack {
                if isHovering && severity >= .warning {
                    Button {
                        model.selectedSessionID = session.id
                        Task { await model.scan(session) }
                    } label: {
                        Text("Handoff")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                            .background(statusColor, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
                } else {
                    Label(severity == .action ? "Critical" : severity.title, systemImage: severity.symbol)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(statusColor.opacity(0.12), in: Capsule())
                }
            }
            .frame(width: 90, alignment: .center)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(isSelected ? Color.accentColor.opacity(0.65) : .clear, lineWidth: 1.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .animation(.easeOut(duration: 0.12), value: isSelected)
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
        if isHovering { return Color.primary.opacity(0.04) }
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
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(model.connectionState == .connected ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text("CODEX SESSION MONITOR")
                        .font(.caption2.weight(.bold))
                        .tracking(0.7)
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(activeCount.formatted())
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("active sessions tracking")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            HStack(spacing: 20) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(model.attentionSessions.count.formatted())
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(model.attentionSessions.isEmpty ? Color.secondary : Color.orange)
                    Text("Need Attention")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Divider().frame(height: 28)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(model.totalActiveBytes.lillyFileSize)
                        .font(.title3.weight(.bold).monospacedDigit())
                    Text("Total Storage")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SessionDetailModal: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    let session: CodexSession

    @State private var inspectorTab: InspectorTab = .overview
    @State private var isHandoffExpanded = true
    @State private var isGoalExpanded = true

    private enum InspectorTab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case analysis = "Context Breakdown"
        case handoff = "Handoff Studio"
        case statistics = "Statistics"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Single Unified Modal Header
            VStack(alignment: .leading, spacing: 12) {
                // Top Row: Project Badge + Title + Severity Status + Close Button
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(session.projectName)
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(.secondary.opacity(0.14), in: Capsule())
                                .foregroundStyle(.secondary)

                            Text(session.title)
                                .font(.title3.weight(.bold))
                                .lineLimit(1)
                        }

                        Text(session.cwd)
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }

                    Spacer()

                    HStack(spacing: 10) {
                        let severity = model.severity(for: session)
                        Label(severity == .action ? "Critical Handoff" : severity.title, systemImage: severity.symbol)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(severity == .action ? .red : severity == .warning ? .orange : .green)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background((severity == .action ? Color.red : severity == .warning ? Color.orange : Color.green).opacity(0.12), in: Capsule())

                        Button {
                            model.selectedSessionID = nil
                            dismiss()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.escape, modifiers: [])
                        .help("Close (Esc)")
                    }
                }

                // Tab Switcher with Standalone Statistics Button on the right
                HStack {
                    Picker("Inspector Tab", selection: $inspectorTab) {
                        Text(InspectorTab.overview.rawValue).tag(InspectorTab.overview)
                        Text(InspectorTab.analysis.rawValue).tag(InspectorTab.analysis)
                        Text(InspectorTab.handoff.rawValue).tag(InspectorTab.handoff)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Spacer()

                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                            inspectorTab = .statistics
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chart.bar.xaxis")
                                .font(.caption.weight(.bold))
                            Text("Statistics")
                                .font(.caption.weight(.bold))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(inspectorTab == .statistics ? Color.accentColor : Color.secondary.opacity(0.12), in: Capsule())
                        .foregroundStyle(inspectorTab == .statistics ? Color.white : Color.primary)
                    }
                    .buttonStyle(LillyPressableButtonStyle())
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 14)
            .background(.regularMaterial)

            Divider()

            // Scrollable Content per Tab
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch inspectorTab {
                    case .overview:
                        overviewTabContent
                    case .analysis:
                        analysisTabContent
                    case .handoff:
                        handoffTabContent
                    case .statistics:
                        statisticsTabContent
                    }
                }
                .padding(20)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: 740, height: 750)
        .background(.background)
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

        if let history = model.histories[session.id], history.count >= 2 {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("7-Day Size Growth Timeline")
                        .font(.headline)
                    Spacer()
                    if let rate = model.hourlyGrowth(for: session) {
                        Text("\(rate.lillyFileSize) / hour")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                }

                Chart(history) { snapshot in
                    LineMark(
                        x: .value("Time", snapshot.recordedAt),
                        y: .value("Size", snapshot.bytes)
                    )
                    .interpolationMethod(.monotone)
                    .symbol(.circle)

                    AreaMark(
                        x: .value("Time", snapshot.recordedAt),
                        y: .value("Size", snapshot.bytes)
                    )
                    .foregroundStyle(.tint.opacity(0.12))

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
                .frame(height: 150)
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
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
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }

        // Prepare Handoff Action CTA
        VStack(spacing: 8) {
            if let progress = model.scanProgress {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Analyzing Context (\(Int(progress * 100))%)")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .foregroundStyle(Color.accentColor)

                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                        inspectorTab = .analysis
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Show progress")
                        Image(systemName: "chevron.right")
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .transition(.move(edge: .top).combined(with: .opacity))
            } else {
                InteractiveActionButton(
                    title: "Scan & Analyze Session Context",
                    icon: "sparkles",
                    tintColor: .accentColor,
                    isDisabled: severity < .warning
                ) {
                    Task { await model.scan(session) }
                }
            }
        }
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
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        if let report = model.scanReport, report.sourcePath == session.rolloutPath {
            ScanSummary(report: report)

            VStack(spacing: 8) {
                if model.handoffPhase != .idle && model.handoffPhase != .ready {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("\(model.handoffPhase.rawValue)...")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .foregroundStyle(Color.accentColor)

                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                            inspectorTab = .handoff
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("Show Handoff Studio")
                            Image(systemName: "chevron.right")
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .transition(.move(edge: .top).combined(with: .opacity))
                } else {
                    InteractiveActionButton(
                        title: "Build & Verify Handoff Document",
                        icon: "doc.badge.gearshape",
                        tintColor: .accentColor
                    ) {
                        Task { await model.generateHandoff(for: session) }
                    }
                }
            }
        } else if model.scanProgress == nil {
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
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 4) {
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                            isHandoffExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(isHandoffExpanded ? 90 : 0))

                            Text("Verified Context Handoff")
                                .font(.headline)
                        }
                    }
                    .buttonStyle(.plain)

                    LillyInfoTooltipButton(text: "Cleaned and verified context report containing key decisions, code, and findings stripped of telemetry data, ready for seamless transfer into a new session.")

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

                if isHandoffExpanded {
                    TextEditor(text: $model.handoffMarkdown)
                        .font(.body.monospaced())
                        .frame(minHeight: 220, maxHeight: 340)
                        .padding(6)
                        .scrollBounceBehavior(.basedOnSize)
                        .background(.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.separator))
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                HStack(spacing: 4) {
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                            isGoalExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(isGoalExpanded ? 90 : 0))

                            Text("Current Active Goal / Task")
                                .font(.headline)
                        }
                    }
                    .buttonStyle(.plain)

                    LillyInfoTooltipButton(text: "The main active task or goal. When triggering context handoff, this goal becomes the primary instruction at the start of your new clean Codex session.")
                }

                if isGoalExpanded {
                    TextEditor(text: $model.currentTask)
                        .frame(minHeight: 70, maxHeight: 150)
                        .padding(6)
                        .scrollBounceBehavior(.basedOnSize)
                        .background(.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.separator))
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if model.rolloverPhase == .idle {
                    InteractiveActionButton(
                        title: "Create New Clean Codex Session",
                        icon: "plus.square.on.square",
                        tintColor: .green
                    ) {
                        Task { await model.createNewSession(from: session) }
                    }
                } else if model.rolloverPhase != .ready {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(model.rolloverPhase.rawValue)
                            .font(.callout.weight(.medium))
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }

        if let receipt = model.rolloverReceipt {
            VStack(alignment: .leading, spacing: 10) {
                Label("New Clean Session Created!", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.green)

                LabeledContent("Thread ID", value: receipt.newThreadID)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)

                InteractiveActionButton(
                    title: "Open in Codex App",
                    icon: "arrow.up.forward.app",
                    tintColor: .accentColor
                ) {
                    guard let url = URL(string: "codex://threads/\(receipt.newThreadID)") else { return }
                    NSWorkspace.shared.open(url)
                }

                Label("Original session is safely untouched.", systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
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

    // MARK: Statistics Tab
    @ViewBuilder
    private var statisticsTabContent: some View {
        let pricing = ModelPricing.forModel(session.model)
        let totalTokens = session.tokensUsed > 0 ? Double(session.tokensUsed) : Double(session.fileSize ?? 0) / 4.0
        let inputTokens = totalTokens * 0.82
        let outputTokens = totalTokens * 0.18
        let estimatedCost = (inputTokens / 1_000_000.0 * pricing.inputPricePerM) + (outputTokens / 1_000_000.0 * pricing.outputPricePerM)

        VStack(alignment: .leading, spacing: 16) {
            // Card 1: Token Usage & Cost Estimator
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: "dollarsign.circle.fill")
                            .font(.headline)
                            .foregroundStyle(.green)
                        Text("Estimated API Token Cost")
                            .font(.headline)
                    }

                    LillyInfoTooltipButton(text: "Estimated session cost calculated from raw token volumes using official API pricing rates for \(pricing.modelName).")

                    Spacer()

                    Text(String(format: "$%.3f", estimatedCost))
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.green)
                }

                Divider()

                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Model")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(pricing.modelName)
                            .font(.callout.weight(.bold))
                    }

                    Spacer()

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Total Tokens")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(Int64(totalTokens).formatted())
                            .font(.callout.monospacedDigit().weight(.semibold))
                    }

                    Spacer()

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Input Rate")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(String(format: "$%.2f / 1M", pricing.inputPricePerM))
                            .font(.caption.monospacedDigit())
                    }

                    Spacer()

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Output Rate")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(String(format: "$%.2f / 1M", pricing.outputPricePerM))
                            .font(.caption.monospacedDigit())
                    }
                }
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(.separator.opacity(0.4), lineWidth: 0.5)
            }

            // Card 2: Context Hygiene & Telemetry Noise Ratio
            if let report = model.scanReport, report.sourcePath == session.rolloutPath {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        HStack(spacing: 6) {
                            Image(systemName: "bubbles.and.sparkles.fill")
                                .font(.headline)
                                .foregroundStyle(Color.accentColor)
                            Text("Context Hygiene & Telemetry Ratio")
                                .font(.headline)
                        }

                        LillyInfoTooltipButton(text: "Ratio of high-signal prompt & code facts versus verbose telemetry, build outputs, and duplicate file reads.")

                        Spacer()
                    }

                    let usefulRecords = report.messages.count + report.tools.count
                    let totalRecs = max(1, report.totalRecords)
                    let usefulRatio = min(1.0, Double(usefulRecords) / Double(totalRecs))
                    let noiseRatio = 1.0 - usefulRatio

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Useful Context (\(Int(usefulRatio * 100))%)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.green)
                            Spacer()
                            Text("Telemetry Noise (\(Int(noiseRatio * 100))%)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.orange)
                        }

                        GeometryReader { geo in
                            HStack(spacing: 0) {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color.green)
                                    .frame(width: geo.size.width * usefulRatio)
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color.orange.opacity(0.8))
                                    .frame(width: geo.size.width * noiseRatio)
                            }
                        }
                        .frame(height: 10)
                        .clipShape(Capsule())
                    }

                    HStack(spacing: 12) {
                        Label("\(report.messages.count) Dialog turns", systemImage: "bubble.left.and.bubble.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Label("\(report.tools.count) Tool executions", systemImage: "hammer")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Label("\(report.redactions) Redacted secrets", systemImage: "lock.shield")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(16)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(.separator.opacity(0.4), lineWidth: 0.5)
                }
            }

            // Card 3: Growth Velocity & Activity Pace
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: "gauge.with.needle.fill")
                            .font(.headline)
                            .foregroundStyle(.orange)
                        Text("Growth Pace & Health Trend")
                            .font(.headline)
                    }

                    LillyInfoTooltipButton(text: "Monitors session file size expansion rate and alerts when context threshold is approaching.")

                    Spacer()

                    if let hourly = model.hourlyGrowth(for: session) {
                        Text("\(hourly.lillyFileSize) / hour")
                            .font(.callout.monospacedDigit().weight(.bold))
                            .foregroundStyle(.orange)
                    }
                }

                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Current Size")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                        Text((session.fileSize ?? 0).lillyFileSize)
                            .font(.title3.monospacedDigit().weight(.bold))
                    }

                    Spacer()

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Warning Threshold")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(model.warningBytes.lillyFileSize)
                            .font(.title3.monospacedDigit().weight(.bold))
                            .foregroundStyle(.orange)
                    }

                    Spacer()

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Handoff Ceiling")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(model.actionBytes.lillyFileSize)
                            .font(.title3.monospacedDigit().weight(.bold))
                            .foregroundStyle(.red)
                    }
                }
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(.separator.opacity(0.4), lineWidth: 0.5)
            }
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
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.red)
                .font(.callout)

            VStack(alignment: .leading, spacing: 2) {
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
        .padding(10)
        .background(.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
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
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SESSION SIZE")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .tracking(0.7)
                    Text(session.fileSize?.lillyFileSize ?? "Unavailable")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }

                Spacer(minLength: 8)

                Label(severity.title, systemImage: severity.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(statusColor.opacity(0.12), in: Capsule())
            }

            if let ratio = thresholdRatio {
                VStack(alignment: .leading, spacing: 5) {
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
                columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())],
                alignment: .leading,
                spacing: 12
            ) {
                SessionMetadata(symbol: "cpu", label: "Model", value: session.model ?? "Not specified")
                SessionMetadata(symbol: "dial.medium", label: "Reasoning", value: session.reasoningEffort ?? "Not specified")
                SessionMetadata(symbol: "number", label: "Tokens", value: session.tokensUsed.formatted())
                SessionMetadata(symbol: "clock", label: "Last activity", value: session.updatedAt.lillyRelative)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(.separator.opacity(0.4), lineWidth: 0.5)
        }
    }
}

private struct SessionMetadata: View {
    let symbol: String
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 16)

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
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Label("ANALYSIS COMPLETE", systemImage: "checkmark.circle.fill")
                        .font(.caption2.weight(.bold))
                        .tracking(0.6)
                        .foregroundStyle(.green)
                    Text("Context Composition")
                        .font(.headline)
                    Text("Lilly keeps useful evidence and strips telemetry.")
                        .font(.caption)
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
                Divider().frame(height: 32).padding(.horizontal, 12)
                AnalysisMetric(value: report.tools.count.formatted(), label: "Tool events", symbol: "wrench.and.screwdriver")
                Divider().frame(height: 32).padding(.horizontal, 12)
                AnalysisMetric(value: report.redactions.formatted(), label: "Secrets hidden", symbol: "eye.slash")
            }

            VStack(spacing: 10) {
                ForEach(report.categories.prefix(6)) { category in
                    StorageCategoryRow(category: category, totalBytes: report.sourceSize)
                }
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(.separator.opacity(0.4), lineWidth: 0.5)
        }
    }
}

private struct AnalysisMetric: View {
    let value: String
    let label: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(label, systemImage: symbol)
                .font(.caption2)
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
        VStack(spacing: 4) {
            HStack {
                Text(title).lineLimit(1).font(.caption)
                Spacer()
                Text(category.bytes.lillyFileSize)
                    .font(.caption2.monospacedDigit())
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
        case .verifying: "Checking claims against repository"
        case .repairing: "Correcting discrepancies found by verifier"
        case .saving: "Saving verified handoff"
        default: phase.rawValue
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(.tint.opacity(0.12)).frame(width: 32, height: 32)
                    ProgressView().controlSize(.small)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Building Context Handoff")
                        .font(.headline)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if phase == .summarizing, total > 1 {
                    Text("\(current) / \(total)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 6) {
                ForEach(Array(["Prepare", "Compress", "Compose", "Verify"].enumerated()), id: \.offset) { index, title in
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule()
                            .fill(index <= step ? Color.accentColor : Color.secondary.opacity(0.2))
                            .frame(height: 3.5)
                        Text(title)
                            .font(.caption2.weight(index == step ? .bold : .regular))
                            .foregroundStyle(index <= step ? .primary : .tertiary)
                    }
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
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
                Picker("Handoff & Task Language", selection: $model.handoffLanguage) {
                    ForEach(HandoffLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                Text("Language for LLM handoff summaries and next task instructions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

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
        .onChange(of: model.warningMegabytes) { _, _ in model.validateThresholds() }
        .onChange(of: model.actionMegabytes) { _, _ in model.validateThresholds() }
        .padding(12)
        .frame(width: 540, height: 620)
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

// MARK: - Interactive Button Styles & Micro-Animations

struct LillyPressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.9 : 1.0)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

private struct SettingsIconButton: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                .rotationEffect(.degrees(isHovered ? 45 : 0))
                .padding(6)
                .background(isHovered ? Color.secondary.opacity(0.18) : Color.secondary.opacity(0.08), in: Circle())
                .scaleEffect(isHovered ? 1.08 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) {
                isHovered = hovering
            }
        }
        .help("Settings (⌘,)")
        .accessibilityLabel("Settings")
    }
}

private struct AttentionHeroActionButton: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .rotationEffect(.degrees(isHovered ? 15 : 0))
                Text("Prepare Handoff")
            }
            .font(.caption.weight(.bold))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(isHovered ? Color.orange.opacity(0.9) : Color.orange, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .foregroundStyle(.white)
            .scaleEffect(isHovered ? 1.03 : 1.0)
            .shadow(color: Color.orange.opacity(isHovered ? 0.45 : 0.25), radius: isHovered ? 6 : 3, y: isHovered ? 2 : 1)
        }
        .buttonStyle(LillyPressableButtonStyle())
        .onHover { hovering in
            withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) {
                isHovered = hovering
            }
        }
    }
}

private struct InteractiveActionButton: View {
    let title: String
    let icon: String
    var tintColor: Color = .accentColor
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.callout.weight(.semibold))
                    .offset(x: isHovered && !isDisabled ? 2 : 0)
                Text(title)
                    .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(isDisabled ? Color.secondary.opacity(0.15) : (isHovered ? tintColor.opacity(0.9) : tintColor), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .foregroundStyle(isDisabled ? Color.secondary : Color.white)
            .scaleEffect(isHovered && !isDisabled ? 1.01 : 1.0)
            .shadow(color: isDisabled ? Color.clear : tintColor.opacity(isHovered ? 0.35 : 0.15), radius: isHovered ? 5 : 2, y: isHovered ? 2 : 1)
        }
        .buttonStyle(LillyPressableButtonStyle())
        .disabled(isDisabled)
        .onHover { hovering in
            withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) {
                isHovered = hovering
            }
        }
    }
}

private struct LillyInfoTooltipButton: View {
    let text: String
    @State private var isHovered = false

    var body: some View {
        Image(systemName: "info.circle.fill")
            .font(.subheadline)
            .foregroundStyle(isHovered ? Color.accentColor : Color.secondary.opacity(0.5))
            .scaleEffect(isHovered ? 1.15 : 1.0)
            .padding(.horizontal, 1)
            .popover(isPresented: $isHovered, arrowEdge: .top) {
                Text(text)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(12)
                    .frame(width: 260)
            }
            .onHover { hovering in
                withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) {
                    isHovered = hovering
                }
            }
    }
}

