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
            .overlay(alignment: .bottomTrailing) {
                WorkflowShelf()
                    .padding(18)
            }
    }
}

private struct WorkflowShelf: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let jobs = model.shelfWorkflows

        ScrollView(.vertical) {
            LazyVStack(spacing: 8) {
                ForEach(jobs) { workflow in
                    WorkflowShelfCard(workflow: workflow)
                        .scrollTargetLayout()
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .frame(width: 336, height: min(CGFloat(jobs.count) * 116, 340), alignment: .bottom)
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.32, dampingFraction: 0.9), value: jobs.map(\.id))
    }
}

private struct WorkflowShelfCard: View {
    @EnvironmentObject private var model: AppModel
    let workflow: SessionWorkflowState

    var body: some View {
        let tint = workflow.stage == .failed ? Color.red : Color.accentColor
        let title = workflow.sessionTitle.count <= 60 ? workflow.sessionTitle : workflow.projectName

        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Image(systemName: workflow.stage.symbol)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(tint.opacity(0.1), in: Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(workflow.stage.title)
                            .foregroundStyle(tint)
                        if title != workflow.projectName {
                            Text("·").foregroundStyle(.tertiary)
                            Text(workflow.projectName).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .font(.caption.weight(.medium))
                }

                Spacer(minLength: 4)

                Button { model.hideWorkflow(workflow.sessionID) } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(.quaternary.opacity(0.55), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide activity")
            }

            if let progress = workflow.measuredProgress, workflow.stage.isRunning {
                ProgressView(value: progress)
                    .tint(tint)
            } else if workflow.stage.isRunning {
                ProgressView().controlSize(.mini).tint(tint)
            }

            if let latest = workflow.logs.last?.message {
                Text(latest)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(tint.opacity(0.16), lineWidth: 1) }
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture {
            model.showWorkflow(workflow.sessionID)
            model.selectedSessionID = workflow.sessionID
        }
    }
}

private struct WorkflowProgressPanel: View {
    let workflow: SessionWorkflowState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text(workflow.stage.title).font(.headline)
                    Text(workflow.projectName).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let progress = workflow.measuredProgress {
                    Text(progress, format: .percent.precision(.fractionLength(0)))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            if let progress = workflow.measuredProgress { ProgressView(value: progress) }
            if !workflow.logs.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(workflow.logs.suffix(8)) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(entry.timestamp, style: .time)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                            Text(entry.message).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.separator.opacity(0.45), lineWidth: 0.5) }
    }
}

private struct RolloverReceiptCard: View {
    let receipt: RolloverReceipt

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("New Clean Session Created!", systemImage: "checkmark.circle.fill")
                .font(.headline).foregroundStyle(.green)
            LabeledContent("Thread ID", value: receipt.newThreadID)
                .font(.callout.monospaced()).textSelection(.enabled)
            InteractiveActionButton(title: "Open in Codex App", icon: "arrow.up.forward.app", tintColor: .accentColor) {
                guard let url = URL(string: "codex://threads/\(receipt.newThreadID)") else { return }
                NSWorkspace.shared.open(url)
            }
            Label("Original session is safely untouched.", systemImage: "lock.shield")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.green.opacity(0.3), lineWidth: 1) }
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
                model.startScan(session)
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
                    .accentColor(statusColor)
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
                        model.startScan(session)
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
        case .missing: .green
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                    Picker("Inspector Tab", selection: inspectorTabSelection) {
                        Text(InspectorTab.overview.rawValue).tag(InspectorTab.overview)
                        Text(InspectorTab.analysis.rawValue).tag(InspectorTab.analysis)
                        Text(InspectorTab.handoff.rawValue).tag(InspectorTab.handoff)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Spacer()

                    Button {
                        selectInspectorTab(.statistics)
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
        .onAppear {
            if model.workflowState(for: session.id)?.stage.isRunning == true {
                inspectorTab = .handoff
            }
        }
        .task(id: inspectorTab) {
            let workflow = model.workflowState(for: session.id)
            guard inspectorTab == .statistics,
                  workflow?.stage.isRunning != true,
                  workflow?.report?.sourcePath != session.rolloutPath else { return }
            model.startScan(session)
        }
    }

    private var inspectorTabSelection: Binding<InspectorTab> {
        Binding(
            get: { inspectorTab },
            set: { tab in selectInspectorTab(tab) }
        )
    }

    private func selectInspectorTab(_ tab: InspectorTab) {
        guard !reduceMotion else {
            inspectorTab = tab
            return
        }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
            inspectorTab = tab
        }
    }

    // MARK: Overview Tab
    @ViewBuilder
    private var overviewTabContent: some View {
        let severity = model.severity(for: session)
        let workflow = model.workflowState(for: session.id)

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
            if let progress = workflow?.scanProgress {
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
                    model.startScan(session)
                }
            }
        }
    }

    // MARK: Analysis Tab
    @ViewBuilder
    private var analysisTabContent: some View {
        let workflow = model.workflowState(for: session.id)
        if let progress = workflow?.scanProgress {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: progress)
                Text("Analyzing JSONL records: \((workflow?.scanRecords ?? 0).formatted())")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        if let report = workflow?.report, report.sourcePath == session.rolloutPath {
            ScanSummary(report: report)

            VStack(spacing: 8) {
                if workflow?.stage.isRunning == true {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(workflow?.stage.title ?? "Working")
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
                        model.startHandoff(session)
                    }
                }
            }
        } else if workflow?.scanProgress == nil {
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
        let workflow = model.workflowState(for: session.id)

        if let workflow, workflow.stage.isRunning {
            WorkflowProgressPanel(workflow: workflow)
        } else if let workflow, workflow.stage == .failed {
            ContentUnavailableView {
                Label("Handoff Failed", systemImage: "exclamationmark.triangle.fill")
            } description: {
                Text(workflow.errorMessage ?? "The workflow stopped unexpectedly.")
            } actions: {
                Button("Retry") {
                    if workflow.report == nil { model.startScan(session) }
                    else { model.startHandoff(session) }
                }
            }
        } else if let workflow, !workflow.handoffMarkdown.isEmpty {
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
                        NSPasteboard.general.setString(workflow.handoffMarkdown, forType: .string)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                }

                if isHandoffExpanded {
                    TextEditor(text: Binding(
                        get: { model.workflowState(for: session.id)?.handoffMarkdown ?? "" },
                        set: { model.setHandoffMarkdown($0, for: session.id) }
                    ))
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
                    TextEditor(text: Binding(
                        get: { model.workflowState(for: session.id)?.currentTask ?? "" },
                        set: { model.setCurrentTask($0, for: session.id) }
                    ))
                        .frame(minHeight: 70, maxHeight: 150)
                        .padding(6)
                        .scrollBounceBehavior(.basedOnSize)
                        .background(.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.separator))
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if workflow.receipt == nil {
                    InteractiveActionButton(
                        title: "Create New Clean Codex Session",
                        icon: "plus.square.on.square",
                        tintColor: .green
                    ) {
                        model.startRollover(session)
                    }
                }
            }
            if let receipt = workflow.receipt {
                RolloverReceiptCard(receipt: receipt)
            }
        } else {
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
        let workflow = model.workflowState(for: session.id)
        if let report = workflow?.report, report.sourcePath == session.rolloutPath {
            SessionStatisticsView(session: session, report: report, actionThreshold: model.actionBytes)
        } else if let progress = workflow?.scanProgress {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Indexing session statistics")
                        .font(.headline)
                    Spacer()
                    Text(progress, format: .percent.precision(.fractionLength(0)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: progress)
                Text("Streaming JSONL · \((workflow?.scanRecords ?? 0).formatted()) records")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else {
            ContentUnavailableView(
                "Statistics Not Indexed",
                systemImage: "chart.xyaxis.line",
                description: Text("Open this tab to stream and cache the real rollout statistics.")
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
        case .missing: .green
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
                        .accentColor(statusColor)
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

            if !model.runningWorkflows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Activity").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(model.runningWorkflows.prefix(4)) { workflow in
                        Button {
                            model.showWorkflow(workflow.sessionID)
                            model.selectedSessionID = workflow.sessionID
                            openWindow(id: "main")
                        } label: {
                            Label(workflow.stage.title, systemImage: workflow.stage.symbol).lineLimit(1)
                        }
                    }
                }
                Divider()
            }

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
    @EnvironmentObject private var updater: UpdaterController
    @State private var showSignOutConfirmation = false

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
                CodexAccountControls(showSignOutConfirmation: $showSignOutConfirmation)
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

            Section("Updates") {
                Toggle("Automatically check for updates", isOn: Binding(
                    get: { updater.automaticallyChecksForUpdates },
                    set: { updater.automaticallyChecksForUpdates = $0 }
                ))
                if updater.isSourceBuild {
                    Text(updater.sourceStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        if updater.isChecking || updater.isInstalling {
                            ProgressView().controlSize(.small)
                        }
                        if updater.sourceUpdateAvailable {
                            Button(updater.isInstalling ? "Updating…" : "Update Now") {
                                updater.installSourceUpdate(hasActiveWorkflows: !model.runningWorkflows.isEmpty)
                            }
                            .disabled(updater.isInstalling || !model.runningWorkflows.isEmpty)
                        }
                        Button("Copy AI Agent Instruction") { updater.copyAIUpdateInstruction() }
                        Spacer()
                        Button("Check Now") { updater.checkForUpdates() }
                            .disabled(!updater.canCheckForUpdates)
                    }
                } else {
                    HStack {
                        Text("Signed updates are checked once a day.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Check Now") { updater.checkForUpdates() }
                            .disabled(!updater.canCheckForUpdates)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task { await model.refreshAccount() }
        .onChange(of: model.warningMegabytes) { _, _ in model.validateThresholds() }
        .onChange(of: model.actionMegabytes) { _, _ in model.validateThresholds() }
        .confirmationDialog(
            "Sign out of Codex?",
            isPresented: $showSignOutConfirmation,
            titleVisibility: .visible
        ) {
            Button("Sign Out", role: .destructive) { Task { await model.signOut() } }
        } message: {
            Text("Lilly and other Codex clients using this CODEX_HOME will need you to sign in again.")
        }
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

private struct CodexAccountControls: View {
    @EnvironmentObject private var model: AppModel
    @Binding var showSignOutConfirmation: Bool

    var body: some View {
        if model.account.connected {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.account.email ?? "ChatGPT account connected")
                        .font(.body.weight(.medium))
                    HStack(spacing: 6) {
                        if let plan = model.account.planType { Text(plan.capitalized) }
                        if let authMode = model.account.authMode { Text(authMode == "chatgpt" ? "ChatGPT" : authMode) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }

            HStack {
                if let used = model.account.rateLimitUsedPercent {
                    Text("Weekly usage: \(used)%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Refresh") { Task { await model.refreshAccount() } }
                Button("Sign Out", role: .destructive) { showSignOutConfirmation = true }
            }
        } else {
            switch model.loginState {
            case .idle:
                VStack(alignment: .leading, spacing: 8) {
                    Text("Connect your ChatGPT account to analyze sessions and create handoffs.")
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Continue with ChatGPT") { model.signIn(to: .browser) }
                            .buttonStyle(.borderedProminent)
                        Button("Use Device Code") { model.signIn(to: .deviceCode) }
                    }
                }

            case .starting(let method):
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(method == .browser ? "Preparing browser sign-in…" : "Requesting device code…")
                    Spacer()
                    Button("Cancel") { Task { await model.cancelLogin() } }
                }

            case .waiting(let attempt):
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(attempt.method == .browser ? "Complete sign-in in your browser" : "Enter this code on the OpenAI sign-in page")
                    }
                    if let code = attempt.userCode {
                        Text(code)
                            .font(.title3.monospaced().weight(.bold))
                            .textSelection(.enabled)
                    }
                    HStack {
                        Button(attempt.method == .browser ? "Open Browser Again" : "Open Sign-In Page") {
                            model.reopenLoginPage()
                        }
                        if let code = attempt.userCode {
                            Button("Copy Code") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(code, forType: .string)
                            }
                        }
                        Spacer()
                        Button("Cancel") { Task { await model.cancelLogin() } }
                    }
                }

            case .failed(let message):
                VStack(alignment: .leading, spacing: 8) {
                    Label("Sign-in failed", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    HStack {
                        Button("Try Browser Sign-In") { model.signIn(to: .browser) }
                        Button("Try Device Code") { model.signIn(to: .deviceCode) }
                    }
                }
            }
        }

        Text("Codex stores and refreshes credentials. Lilly never reads or saves your tokens.")
            .font(.caption)
            .foregroundStyle(.secondary)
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

struct LillyInfoTooltipButton: View {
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
