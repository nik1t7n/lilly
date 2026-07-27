import Charts
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(selection: $model.scope) {
                Section("Sessions") {
                    Label("Active", systemImage: SessionScope.active.symbol).tag(SessionScope.active)
                    Label("Attention · \(model.attentionSessions.count)", systemImage: SessionScope.attention.symbol).tag(SessionScope.attention)
                    Label("Archive", systemImage: SessionScope.archive.symbol).tag(SessionScope.archive)
                }
                Section("Codex") {
                    Label(model.connectionState.label, systemImage: model.connectionState == .connected ? "checkmark.circle" : "bolt.slash")
                    Text(model.account.detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Lilly")
            .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 270)
        } content: {
            SessionDashboard()
                .navigationTitle("Codex Sessions")
                .navigationSplitViewColumnWidth(min: 580, ideal: 660, max: 780)
        } detail: {
            if let session = model.selectedSession {
                SessionDetail(session: session)
                    .navigationSplitViewColumnWidth(min: 380, ideal: 480, max: 600)
            } else {
                ContentUnavailableView(
                    "Select a session",
                    systemImage: "sidebar.right",
                    description: Text("Size, growth signals, and safe actions will appear here.")
                )
            }
        }
        .searchable(text: $model.search, prompt: "Session or project")
        .toolbar {
            ToolbarItem {
                Button { Task { await model.refresh() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(model.isLoading)
            }
        }
        .frame(minWidth: 1120, minHeight: 680)
    }
}

private struct SessionDashboard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SessionMonitoringHeader()
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.attentionSessions.count)

            if let error = model.errorMessage {
                ErrorBanner(message: error) { model.errorMessage = nil }
            }

            HStack {
                Text(model.scope.title)
                    .font(.title2.weight(.semibold))
            }

            VStack(spacing: 0) {
                SessionRowHeader()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.visibleSessions) { session in
                            Button {
                                model.selectedSessionID = session.id
                            } label: {
                                SessionRow(
                                    session: session,
                                    severity: model.severity(for: session),
                                    isSelected: model.selectedSessionID == session.id
                                )
                            }
                            .buttonStyle(.plain)

                            if session.id != model.visibleSessions.last?.id {
                                Divider()
                                    .padding(.horizontal, 18)
                            }
                        }
                    }
                    .padding(8)
                }
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(.separator.opacity(0.4), lineWidth: 0.5)
            }
        }
        .padding(24)
    }
}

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

private struct SessionRowHeader: View {
    var body: some View {
        HStack(spacing: 16) {
            Text("Session").frame(maxWidth: .infinity, alignment: .leading)
            Text("Size").frame(width: 80, alignment: .leading)
            Text("Activity").frame(width: 90, alignment: .leading)
            Text("Status").frame(width: 140, alignment: .leading)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 7)
    }
}

private struct SessionRow: View {
    let session: CodexSession
    let severity: SessionSeverity
    let isSelected: Bool
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title).lineLimit(1)
                Text(session.projectName).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(session.fileSize?.lillyFileSize ?? "Missing")
                .monospacedDigit()
                .frame(width: 80, alignment: .leading)
            Text(session.updatedAt.lillyRelative)
                .frame(width: 90, alignment: .leading)
            Label(severity == .action ? "Handoff" : severity.title, systemImage: severity.symbol)
                .foregroundStyle(severity == .action ? .red : severity == .warning ? .orange : .secondary)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(statusColor.opacity(0.1), in: Capsule())
                .frame(width: 140, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(isSelected ? Color.accentColor.opacity(0.55) : .clear, lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
        if isSelected { return .accentColor.opacity(0.12) }
        if isHovering { return .secondary.opacity(0.08) }
        return .clear
    }
}

private struct SessionMonitoringHeader: View {
    @EnvironmentObject private var model: AppModel

    private var activeCount: Int {
        model.sessions.lazy.filter { !$0.archived }.count
    }

    var body: some View {
        HStack(alignment: .center, spacing: 22) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(connectionColor)
                        .frame(width: 7, height: 7)
                    Text(model.connectionState == .connected ? "LIVE MONITORING" : model.connectionState.label.uppercased())
                        .font(.caption2.weight(.semibold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(activeCount.formatted())
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("active sessions")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }

                Text(model.connectionState == .connected ? "Codex connected · sizes update automatically" : "Reconnect Codex to resume monitoring")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            HStack(spacing: 0) {
                metric(
                    value: model.attentionSessions.count.formatted(),
                    label: "Need attention",
                    color: model.attentionSessions.isEmpty ? .secondary : .orange
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !model.attentionSessions.isEmpty else { return }
                    model.scope = .attention
                    model.selectedSessionID = model.attentionSessions.max {
                        ($0.fileSize ?? 0) < ($1.fileSize ?? 0)
                    }?.id
                }

                Divider()
                    .frame(height: 42)
                    .padding(.horizontal, 20)

                metric(
                    value: model.largestActiveSession?.fileSize?.lillyFileSize ?? "—",
                    label: "Largest session",
                    color: .primary
                )
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .background(Color.accentColor.opacity(0.055), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.accentColor.opacity(0.14), lineWidth: 0.7)
        }
        .accessibilityElement(children: .contain)
    }

    private func metric(value: String, label: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(color)
                .contentTransition(.numericText())
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(minWidth: 92, alignment: .leading)
    }

    private var connectionColor: Color {
        model.connectionState == .connected ? .green : .orange
    }
}

private struct SessionDetail: View {
    @EnvironmentObject private var model: AppModel
    let session: CodexSession

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(session.title)
                        .font(.title2.weight(.semibold))
                        .lineLimit(3)
                    Text(session.cwd)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                let severity = model.severity(for: session)
                SessionHealthSummary(
                    session: session,
                    severity: severity,
                    actionThreshold: model.actionBytes
                )

                let history = model.history(for: session.id)
                if history.count > 1 {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("7-day growth").font(.headline)
                        Chart(history) { point in
                            LineMark(
                                x: .value("Time", point.recordedAt),
                                y: .value("Size", point.bytes)
                            )
                            .foregroundStyle(.tint)
                        }
                        .chartYAxis {
                            AxisMarks { value in
                                AxisGridLine()
                                AxisValueLabel {
                                    if let bytes = value.as(Int64.self) { Text(bytes.lillyFileSize) }
                                }
                            }
                        }
                        .frame(height: 150)
                        .accessibilityLabel("Session file growth over seven days")
                    }
                }

                if shouldShowPreview {
                    Text(session.preview)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(8)
                }

                if let progress = model.scanProgress {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: progress)
                        Text("Records analyzed: \(model.scanRecords.formatted())")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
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
                        Button("Build and verify handoff") {
                            Task { await model.generateHandoff(for: session) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                if model.handoffPhase == .ready, !model.handoffMarkdown.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Handoff").font(.title3.weight(.semibold))
                        TextEditor(text: $model.handoffMarkdown)
                            .font(.body.monospaced())
                            .frame(minHeight: 320)
                            .padding(6)
                            .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.separator))
                        Text("Current task").font(.headline)
                        TextEditor(text: $model.currentTask)
                            .frame(minHeight: 90)
                            .padding(6)
                            .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.separator))

                        if model.rolloverPhase == .idle {
                            Button("Create new session") {
                                Task { await model.createNewSession(from: session) }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        } else if model.rolloverPhase != .ready {
                            HStack {
                                ProgressView()
                                Text(model.rolloverPhase.rawValue)
                            }
                        }
                    }
                }

                if let receipt = model.rolloverReceipt {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("New session ready", systemImage: "checkmark.circle.fill")
                            .font(.headline)
                            .foregroundStyle(.green)
                        LabeledContent("Thread ID", value: receipt.newThreadID)
                            .textSelection(.enabled)
                        if receipt.sourceArchivedAt == nil {
                            Button("Archive old session") {
                                Task { await model.archiveSource() }
                            }
                        } else {
                            HStack {
                                Text("Old session archived").foregroundStyle(.secondary)
                                Button("Restore") { Task { await model.unarchiveSource() } }
                            }
                        }
                    }
                    .padding(14)
                    .background(.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                Button("Prepare handoff") {
                    Task { await model.scan(session) }
                }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(severity < .warning || model.scanProgress != nil)
                    .help(severity < .warning ? "This session is below the warning threshold" : "Analyze the session without changing its source file")
            }
            .padding(24)
        }
        .navigationTitle(session.projectName)
    }

    private var shouldShowPreview: Bool {
        let title = session.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let preview = session.preview.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !preview.isEmpty else { return false }
        return String(title.prefix(100)) != String(preview.prefix(100))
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
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SESSION SIZE")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .tracking(0.7)
                    Text(session.fileSize?.lillyFileSize ?? "Unavailable")
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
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
                VStack(alignment: .leading, spacing: 7) {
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
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(thresholdSummary). Handoff threshold: \(actionThreshold.lillyFileSize)")
            } else {
                Text(thresholdSummary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Divider()

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible())],
                alignment: .leading,
                spacing: 16
            ) {
                SessionMetadata(symbol: "cpu", label: "Model", value: session.model ?? "Not specified")
                SessionMetadata(symbol: "dial.medium", label: "Reasoning", value: session.reasoningEffort ?? "Not specified")
                SessionMetadata(symbol: "number", label: "Tokens", value: session.tokensUsed.formatted())
                SessionMetadata(symbol: "clock", label: "Last activity", value: session.updatedAt.lillyRelative)
            }
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(.separator.opacity(0.45), lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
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
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct ScanSummary: View {
    let report: SessionScanReport

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("ANALYSIS COMPLETE", systemImage: "checkmark.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .tracking(0.6)
                        .foregroundStyle(.green)
                    Text("What fills this session")
                        .font(.title3.weight(.semibold))
                    Text("Lilly keeps the useful evidence and removes repeated technical history before Codex sees it.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Text(report.totalRecords.formatted())
                    .font(.headline.monospacedDigit())
                    .contentTransition(.numericText())
                Text("records")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 0) {
                AnalysisMetric(value: report.messages.count.formatted(), label: "Messages", symbol: "text.bubble")
                Divider().frame(height: 36).padding(.horizontal, 14)
                AnalysisMetric(value: report.tools.count.formatted(), label: "Tool events", symbol: "wrench.and.screwdriver")
                Divider().frame(height: 36).padding(.horizontal, 14)
                AnalysisMetric(value: report.redactions.formatted(), label: "Secrets hidden", symbol: "eye.slash")
            }

            VStack(spacing: 13) {
                ForEach(report.categories.prefix(6)) { category in
                    StorageCategoryRow(category: category, totalBytes: report.sourceSize)
                }
            }
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(.separator.opacity(0.45), lineWidth: 0.5)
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
        .accessibilityElement(children: .combine)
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
        VStack(spacing: 6) {
            HStack {
                Text(title).lineLimit(1)
                Spacer()
                Text(category.bytes.lillyFileSize)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            ProgressView(value: fraction)
                .tint(.accentColor)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(category.bytes.lillyFileSize)")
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
        case .repairing: "Correcting discrepancies found by the verifier"
        case .saving: "Saving the verified handoff"
        default: phase.rawValue
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(.tint.opacity(0.12)).frame(width: 38, height: 38)
                    ProgressView().controlSize(.small)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Building your handoff")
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

            HStack(spacing: 7) {
                ForEach(Array(["Prepare", "Compress", "Compose", "Verify"].enumerated()), id: \.offset) { index, title in
                    VStack(alignment: .leading, spacing: 6) {
                        Capsule()
                            .fill(index <= step ? Color.accentColor : Color.secondary.opacity(0.18))
                            .frame(height: 4)
                        Text(title)
                            .font(.caption2.weight(index == step ? .semibold : .regular))
                            .foregroundStyle(index <= step ? .primary : .secondary)
                    }
                }
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(.separator.opacity(0.45), lineWidth: 0.5)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Building handoff. \(detail)")
    }
}

struct MenuBarView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let session = model.largestActiveSession {
                Text(session.title).font(.headline).lineLimit(1)
                Label(session.fileSize?.lillyFileSize ?? "File missing", systemImage: model.severity(for: session).symbol)
                Text(session.projectName).font(.caption).foregroundStyle(.secondary)
            } else {
                ContentUnavailableView("No sessions", systemImage: "bubble.left.and.exclamationmark.bubble.right")
            }
            Divider()
            Button("Open Lilly") { openWindow(id: "main") }
            Button("Refresh") { Task { await model.refresh() } }
            SettingsLink { Text("Settings") }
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
            }
            Section("Codex") {
                LabeledContent("Status", value: model.connectionState.label)
                LabeledContent("Account", value: model.account.detail)
            }
            Section("System") {
                Toggle("Launch Lilly at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
            }
        }
        .formStyle(.grouped)
        .padding()
        .frame(width: 480, height: 410)
    }
}
