import Foundation
import AppKit
import ServiceManagement
import UserNotifications

@MainActor
final class AppModel: ObservableObject {
    @Published var sessions: [CodexSession] = []
    @Published var selectedSessionID: String? {
        didSet {
            guard selectedSessionID != oldValue else { return }
            Task { await restoreWorkflow(for: selectedSessionID) }
        }
    }
    @Published var connectionState: AppConnectionState = .starting
    @Published var account = AccountSummary()
    @Published var loginState: CodexLoginState = .idle
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var searchInput = "" {
        didSet { scheduleSearch() }
    }
    @Published private(set) var search = ""
    @Published var scope: SessionScope = .active { didSet { currentPage = 0 } }
    @Published var projectFilter = "" { didSet { currentPage = 0 } }
    @Published var sessionSort: SessionSort = .priority { didSet { currentPage = 0 } }
    @Published var currentPage = 0
    @Published var histories: [String: [SizeSnapshot]] = [:]
    @Published private(set) var workflows: [String: SessionWorkflowState] = [:]
    @Published var launchAtLogin = false
    @Published var codexHomePath = "Detecting…"
    @Published var diagnosticResult = ""
    @Published var completedTransfers = 0
    @Published var availableModels: [CodexModelOption] = []
    @Published var analysisModel: String {
        didSet { UserDefaults.standard.set(analysisModel, forKey: "analysisModel") }
    }
    @Published var analysisReasoningEffort: String {
        didSet { UserDefaults.standard.set(analysisReasoningEffort, forKey: "analysisReasoningEffort") }
    }
    @Published var notificationsEnabled: Bool {
        didSet { UserDefaults.standard.set(notificationsEnabled, forKey: "notificationsEnabled") }
    }
    @Published var monitoringPaused: Bool {
        didSet { UserDefaults.standard.set(monitoringPaused, forKey: "monitoringPaused") }
    }
    @Published var handoffTokenLimit: Int {
        didSet {
            UserDefaults.standard.set(handoffTokenLimit, forKey: "handoffTokenLimit")
        }
    }
    @Published var appearance: AppAppearance {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance") }
    }
    @Published var handoffLanguage: HandoffLanguage {
        didSet { UserDefaults.standard.set(handoffLanguage.rawValue, forKey: "handoffLanguage") }
    }

    @Published var warningMegabytes: Double {
        didSet { UserDefaults.standard.set(warningMegabytes, forKey: "warningMegabytes") }
    }
    @Published var actionMegabytes: Double {
        didSet { UserDefaults.standard.set(actionMegabytes, forKey: "actionMegabytes") }
    }

    private let appServer = CodexAppServer()
    private let repository = SessionRepository()
    private let metrics = MetricsStore()
    private let scanner = SessionScanner()
    private lazy var handoffEngine = HandoffEngine(appServer: appServer)
    private lazy var rollover = RolloverCoordinator(appServer: appServer)
    private var monitor: SessionFileMonitor?
    private var refreshTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var loginTask: Task<Void, Never>?
    private var workflowTasks: [String: Task<Void, Never>] = [:]
    private let pageSize = 10

    init() {
        let savedLang = UserDefaults.standard.string(forKey: "handoffLanguage").flatMap(HandoffLanguage.init(rawValue:)) ?? .english
        handoffLanguage = savedLang
        warningMegabytes = UserDefaults.standard.object(forKey: "warningMegabytes") as? Double ?? 100
        actionMegabytes = UserDefaults.standard.object(forKey: "actionMegabytes") as? Double ?? 150
        appearance = AppAppearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system
        notificationsEnabled = UserDefaults.standard.object(forKey: "notificationsEnabled") as? Bool ?? true
        monitoringPaused = UserDefaults.standard.bool(forKey: "monitoringPaused")
        handoffTokenLimit = UserDefaults.standard.object(forKey: "handoffTokenLimit") as? Int ?? 20_000
        analysisModel = UserDefaults.standard.string(forKey: "analysisModel") ?? ""
        analysisReasoningEffort = UserDefaults.standard.string(forKey: "analysisReasoningEffort") ?? ""
        Task.detached(priority: .utility) {
            let isEnabled = SMAppService.mainApp.status == .enabled
            await MainActor.run { [weak self] in
                self?.launchAtLogin = isEnabled
            }
        }
    }

    var warningBytes: Int64 { Int64(warningMegabytes * 1_000_000) }
    var actionBytes: Int64 { Int64(actionMegabytes * 1_000_000) }

    var filteredSessions: [CodexSession] {
        let query = search.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return sessions
            .filter { session in
                switch scope {
                case .active: !session.archived
                case .attention:
                    !session.archived && [.warning, .action].contains(session.severity(warningBytes: warningBytes, actionBytes: actionBytes))
                case .archive: session.archived
                }
            }
            .filter {
                projectFilter.isEmpty || $0.projectName == projectFilter
            }
            .filter { query.isEmpty || fuzzyMatch(query, in: "\($0.title) \($0.projectName) \($0.preview)") }
            .sorted { leftSession, rightSession in
                switch sessionSort {
                case .size:
                    return (leftSession.fileSize ?? -1) > (rightSession.fileSize ?? -1)
                case .activity:
                    return leftSession.updatedAt > rightSession.updatedAt
                case .priority:
                    break
                }
                let left = leftSession.severity(warningBytes: warningBytes, actionBytes: actionBytes)
                let right = rightSession.severity(warningBytes: warningBytes, actionBytes: actionBytes)
                if left != right { return left > right }
                return (leftSession.fileSize ?? -1) > (rightSession.fileSize ?? -1)
            }
    }

    var visibleSessions: [CodexSession] {
        let start = min(currentPage * pageSize, filteredSessions.count)
        let end = min(start + pageSize, filteredSessions.count)
        return Array(filteredSessions[start..<end])
    }

    var pageCount: Int { max(1, Int(ceil(Double(filteredSessions.count) / Double(pageSize)))) }
    var projects: [String] { Array(Set(sessions.map(\.projectName))).sorted() }

    func previousPage() { currentPage = max(0, currentPage - 1) }
    func nextPage() { currentPage = min(pageCount - 1, currentPage + 1) }

    func validateThresholds() {
        guard warningMegabytes.isFinite, actionMegabytes.isFinite else {
            warningMegabytes = 100
            actionMegabytes = 150
            return
        }
        warningMegabytes = max(1, min(warningMegabytes, 100_000))
        actionMegabytes = max(warningMegabytes + 1, min(actionMegabytes, 100_000))
    }

    var selectedSession: CodexSession? {
        get { sessions.first { $0.id == selectedSessionID } }
        set { selectedSessionID = newValue?.id }
    }

    var attentionSessions: [CodexSession] {
        sessions.filter {
            !$0.archived && [.warning, .action].contains($0.severity(warningBytes: warningBytes, actionBytes: actionBytes))
        }
    }

    var largestActiveSession: CodexSession? {
        sessions.filter { !$0.archived }.max { ($0.fileSize ?? -1) < ($1.fileSize ?? -1) }
    }

    var totalActiveBytes: Int64 {
        sessions.lazy.filter { !$0.archived }.compactMap(\.fileSize).reduce(0, +)
    }

    func hourlyGrowth(for session: CodexSession) -> Int64? {
        let points = history(for: session.id)
        guard let latest = points.last else { return nil }
        let cutoff = latest.recordedAt.addingTimeInterval(-3_600)
        guard let earlier = points.last(where: { $0.recordedAt <= cutoff }) ?? points.first,
              earlier.id != latest.id else { return nil }
        return max(0, latest.bytes - earlier.bytes)
    }

    func start() async {
        guard connectionState != .connected else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            try await appServer.start()
            guard let codexHome = await appServer.codexHome else {
                throw LillyError.invalidResponse("App Server did not return CODEX_HOME")
            }
            codexHomePath = codexHome
            connectionState = .connected
            monitor = SessionFileMonitor { [weak self] in
                Task { @MainActor in self?.scheduleRefresh() }
            }
            if !monitoringPaused {
                monitor?.start(path: URL(fileURLWithPath: codexHome).appendingPathComponent("sessions").path)
            }
            await refresh(codexHome: codexHome)
            await refreshAccount()
            if account.connected {
                try await refreshModels()
            } else {
                availableModels = []
            }
            if notificationsEnabled { await requestNotificationPermission() }
            await appServer.shutdown()
        } catch {
            connectionState = .unavailable(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    func refresh() async {
        guard let codexHome = await appServer.codexHome else { return }
        await refresh(codexHome: codexHome)
    }

    func refreshAccount() async {
        do {
            try await appServer.start()
            let response = try await appServer.account()
            let accountValue = response["account"]
            let connected = accountValue != nil && accountValue != .null
            var updated = AccountSummary()
            updated.connected = connected
            updated.email = accountValue?["email"]?.stringValue
            updated.planType = accountValue?["planType"]?.stringValue
            updated.authMode = accountValue?["type"]?.stringValue
            updated.detail = connected ? (updated.email ?? "ChatGPT account connected") : "Sign in to Codex"
            if let limits = try? await appServer.rateLimits() {
                updated.rateLimitUsedPercent = limits["rateLimits"]?["primary"]?["usedPercent"]?.intValue
            }
            account = updated
        } catch {
            account.detail = error.localizedDescription
        }
    }

    func signIn(to method: CodexLoginMethod) {
        loginTask?.cancel()
        loginState = .starting(method)
        loginTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await appServer.start()
                let attempt = try await appServer.startChatGPTLogin(method: method)
                guard !Task.isCancelled else { return }
                loginState = .waiting(attempt)
                NSWorkspace.shared.open(attempt.url)
                try await appServer.waitForLogin(id: attempt.id)
                guard !Task.isCancelled else { return }
                await refreshAccount()
                if account.connected { try await refreshModels() }
                loginState = .idle
            } catch {
                guard !Task.isCancelled else { return }
                loginState = .failed(error.localizedDescription)
            }
        }
    }

    func reopenLoginPage() {
        guard case .waiting(let attempt) = loginState else { return }
        NSWorkspace.shared.open(attempt.url)
    }

    func cancelLogin() async {
        guard case .waiting(let attempt) = loginState else {
            loginTask?.cancel()
            loginState = .idle
            return
        }
        loginTask?.cancel()
        do {
            try await appServer.cancelLogin(id: attempt.id)
        } catch {
            loginState = .failed(error.localizedDescription)
            return
        }
        loginState = .idle
    }

    func signOut() async {
        loginTask?.cancel()
        do {
            try await appServer.start()
            try await appServer.logout()
            account = AccountSummary(detail: "Sign in to Codex")
            availableModels = []
            loginState = .idle
        } catch {
            loginState = .failed(error.localizedDescription)
        }
    }

    var selectedAnalysisModel: CodexModelOption? {
        availableModels.first { $0.id == analysisModel }
    }

    var availableReasoningEfforts: [CodexModelOption.Effort] {
        selectedAnalysisModel?.efforts ?? []
    }

    func selectAnalysisModel(_ id: String) {
        analysisModel = id
        guard let model = selectedAnalysisModel,
              !model.efforts.contains(where: { $0.id == analysisReasoningEffort }) else { return }
        analysisReasoningEffort = model.defaultEffort
    }

    private func refreshModels() async throws {
        let models = try await appServer.models()
        guard !models.isEmpty else { throw LillyError.invalidResponse("Codex returned no available models") }
        availableModels = models
        if !models.contains(where: { $0.id == analysisModel }) {
            analysisModel = (models.first(where: \.isDefault) ?? models[0]).id
        }
        selectAnalysisModel(analysisModel)
    }

    func severity(for session: CodexSession) -> SessionSeverity {
        session.severity(warningBytes: warningBytes, actionBytes: actionBytes)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        Task.detached(priority: .userInitiated) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try await SMAppService.mainApp.unregister()
                }
                let status = SMAppService.mainApp.status == .enabled
                await MainActor.run { [weak self] in
                    self?.launchAtLogin = status
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.errorMessage = "Could not update launch at login: \(error.localizedDescription)"
                }
            }
        }
    }

    func setMonitoringPaused(_ paused: Bool) {
        monitoringPaused = paused
        if paused {
            monitor?.stop()
        } else if codexHomePath != "Detecting…" {
            monitor?.start(path: URL(fileURLWithPath: codexHomePath).appendingPathComponent("sessions").path)
            Task { await refresh() }
        }
    }

    func setCodexHome(_ path: String?) async {
        guard runningWorkflows.isEmpty else {
            errorMessage = "Wait for active workflows before changing CODEX_HOME."
            return
        }
        if let path, !path.isEmpty {
            UserDefaults.standard.set(path, forKey: "customCodexHome")
        } else {
            UserDefaults.standard.removeObject(forKey: "customCodexHome")
        }
        monitor?.stop()
        await appServer.shutdown()
        connectionState = .starting
        await start()
    }

    func runDiagnostics() async {
        diagnosticResult = "Checking…"
        await refreshAccount()
        await refresh()
        do {
            try await refreshModels()
        } catch {
            diagnosticResult = "Diagnostics failed: \(error.localizedDescription)"
            if runningWorkflows.isEmpty { await appServer.shutdown() }
            return
        }
        diagnosticResult = connectionState == .connected && account.connected
            ? "Connection, authorization, models, State DB, and session catalog are available."
            : "Diagnostics failed: \(account.detail)"
        if runningWorkflows.isEmpty { await appServer.shutdown() }
    }

    func history(for threadID: String) -> [SizeSnapshot] {
        histories[threadID] ?? []
    }

    var shelfWorkflows: [SessionWorkflowState] {
        workflows.values
            .filter { !$0.shelfHidden }
            .sorted {
                if $0.stage.isRunning != $1.stage.isRunning { return $0.stage.isRunning }
                return $0.updatedAt > $1.updatedAt
            }
    }

    var runningWorkflows: [SessionWorkflowState] {
        workflows.values.filter(\.stage.isRunning).sorted { $0.startedAt < $1.startedAt }
    }

    func workflowState(for sessionID: String) -> SessionWorkflowState? {
        workflows[sessionID]
    }

    func showWorkflow(_ sessionID: String) {
        updateWorkflow(sessionID) { $0.shelfHidden = false }
    }

    func hideWorkflow(_ sessionID: String) {
        updateWorkflow(sessionID) { $0.shelfHidden = true }
    }

    func setHandoffMarkdown(_ value: String, for sessionID: String) {
        updateWorkflow(sessionID) { $0.handoffMarkdown = value }
    }

    func setCurrentTask(_ value: String, for sessionID: String) {
        updateWorkflow(sessionID) { $0.currentTask = value }
    }

    private func restoreWorkflow(for sessionID: String?) async {
        guard let sessionID, workflows[sessionID] == nil,
              let session = sessions.first(where: { $0.id == sessionID }) else { return }
        do {
            guard let artifact = try await handoffEngine.restoreArtifact(sessionID: sessionID) else { return }
            let receipt = try await rollover.restoreReceipt(nextTo: artifact.markdownURL)
            let now = Date.now
            workflows[sessionID] = SessionWorkflowState(
                sessionID: session.id,
                sessionTitle: session.title,
                projectName: session.projectName,
                generation: UUID(),
                stage: receipt == nil ? .handoffReady : .completed,
                artifact: artifact,
                handoffMarkdown: artifact.markdown,
                currentTask: extractNextStep(from: artifact.markdown),
                receipt: receipt,
                measuredProgress: 1,
                logs: [WorkflowLogEntry(timestamp: now, message: receipt == nil ? "Restored verified handoff" : "Restored completed handoff")],
                shelfHidden: true,
                startedAt: now,
                updatedAt: now
            )
        } catch {
            errorMessage = "Could not restore saved handoff: \(error.localizedDescription)"
        }
    }

    func startScan(_ session: CodexSession) {
        guard workflows[session.id]?.stage.isRunning != true else { return }
        let generation = UUID()
        let now = Date.now
        workflows[session.id] = SessionWorkflowState(
            sessionID: session.id,
            sessionTitle: session.title,
            projectName: session.projectName,
            generation: generation,
            stage: .scanning,
            scanProgress: 0,
            measuredProgress: 0,
            logs: [WorkflowLogEntry(timestamp: now, message: "Started streaming session rollout")],
            shelfHidden: false,
            startedAt: now,
            updatedAt: now
        )
        workflowTasks[session.id] = Task { [weak self] in
            await self?.runScan(session, generation: generation)
        }
    }

    private func runScan(_ session: CodexSession, generation: UUID) async {
        defer { workflowTasks[session.id] = nil }
        do {
            let path = try SessionPathPolicy.validatedPath(session.rolloutPath, codexHome: codexHomePath)
            let report = try await scanner.scan(path: path) { [weak self] fraction, records in
                await MainActor.run {
                    self?.updateWorkflow(session.id, generation: generation) {
                        $0.scanProgress = fraction
                        $0.scanRecords = records
                        $0.measuredProgress = fraction
                    }
                }
            }
            updateWorkflow(session.id, generation: generation) {
                $0.report = report
                $0.scanProgress = nil
                $0.measuredProgress = 1
                $0.stage = .scanReady
                appendLog("Analysis complete · \(report.totalRecords.formatted()) records", to: &$0)
            }
        } catch {
            failWorkflow(session.id, generation: generation, error: error)
        }
    }

    func startHandoff(_ session: CodexSession) {
        guard workflows[session.id]?.stage.isRunning != true else { return }
        guard let report = workflows[session.id]?.report, report.sourcePath == session.rolloutPath else {
            errorMessage = "Scan this session first."
            return
        }
        let generation = UUID()
        let now = Date.now
        workflows[session.id] = SessionWorkflowState(
            sessionID: session.id,
            sessionTitle: session.title,
            projectName: session.projectName,
            generation: generation,
            stage: .handoff(.preparing),
            report: report,
            measuredProgress: nil,
            logs: [WorkflowLogEntry(timestamp: now, message: "Started context compression")],
            shelfHidden: false,
            startedAt: now,
            updatedAt: now
        )
        workflowTasks[session.id] = Task { [weak self] in
            await self?.runHandoff(session, report: report, generation: generation)
        }
    }

    private func runHandoff(_ session: CodexSession, report: SessionScanReport, generation: UUID) async {
        defer { workflowTasks[session.id] = nil }
        do {
            guard selectedAnalysisModel != nil, !analysisReasoningEffort.isEmpty else {
                throw LillyError.verification("Select an available analysis model and reasoning effort in Settings")
            }
            if let artifact = try await handoffEngine.cachedArtifact(
                report: report,
                sessionID: session.id,
                model: analysisModel,
                effort: analysisReasoningEffort,
                maxTokens: handoffTokenLimit
            ) {
                finishHandoff(artifact, sessionID: session.id, generation: generation, cached: true)
                return
            }
            try await appServer.start()
            let artifact = try await handoffEngine.generate(
                report: report,
                session: session,
                model: analysisModel,
                effort: analysisReasoningEffort,
                language: handoffLanguage,
                maxTokens: handoffTokenLimit
            ) { [weak self] phase, current, total in
                await MainActor.run {
                    self?.updateWorkflow(session.id, generation: generation) {
                        let changed = $0.stage != .handoff(phase) || $0.handoffCurrent != current || $0.handoffTotal != total
                        $0.stage = .handoff(phase)
                        $0.handoffCurrent = current
                        $0.handoffTotal = total
                        $0.measuredProgress = total > 1 ? min(Double(current) / Double(total), 1) : nil
                        if changed {
                            let suffix = total > 1 ? " · \(current) of \(total)" : ""
                            self?.appendLog("\(phase.rawValue)\(suffix)", to: &$0)
                        }
                    }
                }
            }
            finishHandoff(artifact, sessionID: session.id, generation: generation, cached: false)
        } catch {
            failWorkflow(session.id, generation: generation, error: error)
        }
    }

    func startRollover(_ session: CodexSession) {
        guard workflows[session.id]?.stage.isRunning != true,
              let state = workflows[session.id], let artifact = state.artifact else { return }
        let generation = UUID()
        let now = Date.now
        workflows[session.id] = SessionWorkflowState(
            sessionID: state.sessionID,
            sessionTitle: state.sessionTitle,
            projectName: state.projectName,
            generation: generation,
            stage: .rollover(.creating),
            artifact: artifact,
            handoffMarkdown: state.handoffMarkdown,
            currentTask: state.currentTask,
            logs: state.logs + [WorkflowLogEntry(timestamp: now, message: "Creating clean Codex session")],
            shelfHidden: false,
            startedAt: state.startedAt,
            updatedAt: now
        )
        workflowTasks[session.id] = Task { [weak self] in
            await self?.runRollover(session, generation: generation)
        }
    }

    private func runRollover(_ session: CodexSession, generation: UUID) async {
        defer { workflowTasks[session.id] = nil }
        guard let state = workflows[session.id], let artifact = state.artifact else { return }
        do {
            try await appServer.start()
            let receipt = try await rollover.create(
                source: session,
                artifact: artifact,
                editedMarkdown: state.handoffMarkdown,
                currentTask: state.currentTask
            ) { [weak self] phase in
                await MainActor.run {
                    self?.updateWorkflow(session.id, generation: generation) {
                        $0.stage = .rollover(phase)
                        $0.measuredProgress = nil
                        self?.appendLog(phase.rawValue, to: &$0)
                    }
                }
            }
            updateWorkflow(session.id, generation: generation) {
                $0.receipt = receipt
                $0.stage = .completed
                $0.measuredProgress = 1
                appendLog("New session verified", to: &$0)
            }
            await refresh()
        } catch {
            failWorkflow(session.id, generation: generation, error: error)
        }
    }

    private func finishHandoff(_ artifact: HandoffArtifact, sessionID: String, generation: UUID, cached: Bool) {
        updateWorkflow(sessionID, generation: generation) {
            $0.artifact = artifact
            $0.handoffMarkdown = artifact.markdown
            $0.currentTask = extractNextStep(from: artifact.markdown)
            $0.stage = .handoffReady
            $0.measuredProgress = 1
            appendLog(cached ? "Reused unchanged verified handoff" : "Handoff verified and saved", to: &$0)
        }
    }

    private func failWorkflow(_ sessionID: String, generation: UUID, error: Error) {
        updateWorkflow(sessionID, generation: generation) {
            $0.stage = .failed
            $0.measuredProgress = nil
            $0.errorMessage = error.localizedDescription
            appendLog("Failed: \(error.localizedDescription)", to: &$0)
        }
    }

    private func updateWorkflow(
        _ sessionID: String,
        generation: UUID? = nil,
        _ update: (inout SessionWorkflowState) -> Void
    ) {
        guard var state = workflows[sessionID], generation == nil || state.generation == generation else { return }
        update(&state)
        state.updatedAt = .now
        workflows[sessionID] = state
    }

    private func appendLog(_ message: String, to state: inout SessionWorkflowState) {
        guard state.logs.last?.message != message else { return }
        state.logs.append(WorkflowLogEntry(timestamp: .now, message: message))
        if state.logs.count > 40 { state.logs.removeFirst(state.logs.count - 40) }
    }

    private func extractNextStep(from markdown: String) -> String {
        let headers = [
            "## Exact Next Step",
            "## Точный следующий шаг",
            "## Next Step",
            "## 下一步",
            "## Siguiente paso",
            "## Nächster Schritt",
            "## Prochaine étape",
            "## 次のステップ",
            "## Próximo passo",
            "## Passaggio successivo",
            "## 다음 단계"
        ]
        for header in headers {
            if let start = markdown.range(of: header) {
                let tail = markdown[start.upperBound...]
                let end = tail.range(of: "\n## ")?.lowerBound ?? tail.endIndex
                return tail[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return ""
    }

    private func refresh(codexHome: String) async {
        do {
            let loaded = try await repository.load(codexHome: codexHome)
            sessions = loaded
            currentPage = min(currentPage, max(0, pageCount - 1))
            try await metrics.record(loaded)
            completedTransfers = countCompletedTransfers()
            if let selectedSessionID {
                histories[selectedSessionID] = try await metrics.history(threadID: selectedSessionID)
            }
            if let largest = loaded.filter({ !$0.archived }).max(by: { ($0.fileSize ?? 0) < ($1.fileSize ?? 0) }) {
                histories[largest.id] = try await metrics.history(threadID: largest.id)
            }
            errorMessage = nil
            await notifyIfNeeded(loaded)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await refresh()
        }
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        let value = searchInput.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            self?.search = value
            self?.currentPage = 0
        }
    }

    private func fuzzyMatch(_ query: String, in text: String) -> Bool {
        let haystack = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        if haystack.contains(query) { return true }
        let words = haystack.split { !$0.isLetter && !$0.isNumber }
        let acronym = String(words.prefix(12).compactMap(\.first))
        return query.split { !$0.isLetter && !$0.isNumber }.allSatisfy { token in
            acronym.contains(token) || words.contains { word in
                word.hasPrefix(token) || (word.count <= token.count + 3 && isSubsequence(token, of: word))
            }
        }
    }

    private func isSubsequence(_ needle: Substring, of haystack: Substring) -> Bool {
        var index = haystack.startIndex
        for character in needle {
            guard let match = haystack[index...].firstIndex(of: character) else { return false }
            index = haystack.index(after: match)
        }
        return true
    }

    private func requestNotificationPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    private func notifyIfNeeded(_ sessions: [CodexSession]) async {
        guard notificationsEnabled else { return }
        guard let session = sessions
            .filter({ !$0.archived && severity(for: $0) == .action })
            .max(by: { ($0.fileSize ?? 0) < ($1.fileSize ?? 0) }) else { return }
        let key = "notified.\(session.id).\(actionBytes)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Codex session reached \((session.fileSize ?? 0).lillyFileSize)"
        content.body = "\(session.title): it is time to prepare a safe handoff."
        content.sound = .default
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: key, content: content, trigger: nil))
        UserDefaults.standard.set(true, forKey: key)
    }

    private func countCompletedTransfers() -> Int {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lilly/Handoffs", isDirectory: true)
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        return children.reduce(into: 0) { count, directory in
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent("rollover.json").path) {
                count += 1
            }
        }
    }
}
