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
            Grid(alignment: .leading, horizontalSpacing: 30, verticalSpacing: 12) {
                GridRow {
                    StatusMetric(title: "Connection", value: model.connectionState.label, symbol: model.connectionState == .connected ? "checkmark.circle.fill" : "bolt.slash")
                    StatusMetric(title: "Active", value: "\(model.sessions.filter { !$0.archived }.count)", symbol: "bubble.left.and.text.bubble.right")
                }
                GridRow {
                    StatusMetric(title: "Attention", value: "\(model.attentionSessions.count)", symbol: "exclamationmark.triangle.fill")
                    if let largest = model.largestActiveSession?.fileSize {
                        StatusMetric(title: "Largest", value: largest.lillyFileSize, symbol: "internaldrive")
                    }
                }
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.attentionSessions.count)

            if let error = model.errorMessage {
                Label(error, systemImage: "exclamationmark.octagon")
                    .foregroundStyle(.red)
                    .padding(12)
                    .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            HStack {
                Text(model.scope.title)
                    .font(.title2.weight(.semibold))
            }

            VStack(spacing: 0) {
                SessionRowHeader()
                Divider()
                List(model.visibleSessions, selection: $model.selectedSessionID) { session in
                    SessionRow(session: session, severity: model.severity(for: session))
                        .tag(session.id)
                }
                .listStyle(.plain)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(24)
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
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }
}

private struct SessionRow: View {
    let session: CodexSession
    let severity: SessionSeverity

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
                .lineLimit(1)
                .frame(width: 140, alignment: .leading)
        }
        .padding(.vertical, 4)
    }
}

private struct StatusMetric: View {
    let title: String
    let value: String
    let symbol: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value)
                    .font(.headline)
                    .monospacedDigit()
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
        }
        .accessibilityElement(children: .combine)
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
                        HStack {
                            ProgressView()
                            Text(model.handoffPhase.rawValue)
                            Spacer()
                            Text(model.handoffProgress).foregroundStyle(.secondary)
                        }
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
        VStack(alignment: .leading, spacing: 10) {
            Text("Analysis summary").font(.title3.weight(.semibold))
            LabeledContent("Records", value: report.totalRecords.formatted())
            LabeledContent("Context messages", value: report.messages.count.formatted())
            LabeledContent("Tool cards", value: report.tools.count.formatted())
            LabeledContent("Secrets redacted", value: report.redactions.formatted())
            ForEach(report.categories.prefix(6)) { category in
                HStack {
                    Text(category.name).lineLimit(1)
                    Spacer()
                    Text(category.bytes.lillyFileSize).monospacedDigit()
                }
                .font(.callout)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
        .frame(width: 480, height: 320)
    }
}
