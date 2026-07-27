import Foundation
import ServiceManagement
import UserNotifications

@MainActor
final class AppModel: ObservableObject {
    @Published var sessions: [CodexSession] = []
    @Published var selectedSessionID: String?
    @Published var connectionState: AppConnectionState = .starting
    @Published var account = AccountSummary()
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var search = ""
    @Published var scope: SessionScope = .active
    @Published var histories: [String: [SizeSnapshot]] = [:]
    @Published var scanReport: SessionScanReport?
    @Published var scanProgress: Double?
    @Published var scanRecords = 0
    @Published var handoffPhase: HandoffPhase = .idle
    @Published var handoffProgress = ""
    @Published var handoffCurrent = 0
    @Published var handoffTotal = 0
    @Published var handoffArtifact: HandoffArtifact?
    @Published var handoffMarkdown = ""
    @Published var currentTask = ""
    @Published var rolloverPhase: RolloverPhase = .idle
    @Published var rolloverReceipt: RolloverReceipt?
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var appearance: AppAppearance {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance") }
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

    init() {
        warningMegabytes = UserDefaults.standard.object(forKey: "warningMegabytes") as? Double ?? 100
        actionMegabytes = UserDefaults.standard.object(forKey: "actionMegabytes") as? Double ?? 150
        appearance = AppAppearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system
    }

    var warningBytes: Int64 { Int64(warningMegabytes * 1_000_000) }
    var actionBytes: Int64 { Int64(actionMegabytes * 1_000_000) }

    var visibleSessions: [CodexSession] {
        sessions
            .filter { session in
                switch scope {
                case .active: !session.archived
                case .attention:
                    !session.archived && [.warning, .action].contains(session.severity(warningBytes: warningBytes, actionBytes: actionBytes))
                case .archive: session.archived
                }
            }
            .filter {
                search.isEmpty || $0.title.localizedCaseInsensitiveContains(search)
                    || $0.cwd.localizedCaseInsensitiveContains(search)
                    || $0.preview.localizedCaseInsensitiveContains(search)
            }
            .sorted {
                let left = $0.severity(warningBytes: warningBytes, actionBytes: actionBytes)
                let right = $1.severity(warningBytes: warningBytes, actionBytes: actionBytes)
                if left != right { return left > right }
                return ($0.fileSize ?? -1) > ($1.fileSize ?? -1)
            }
    }

    var selectedSession: CodexSession? {
        sessions.first { $0.id == selectedSessionID }
    }

    var attentionSessions: [CodexSession] {
        sessions.filter {
            !$0.archived && [.warning, .action].contains($0.severity(warningBytes: warningBytes, actionBytes: actionBytes))
        }
    }

    var largestActiveSession: CodexSession? {
        sessions.filter { !$0.archived }.max { ($0.fileSize ?? -1) < ($1.fileSize ?? -1) }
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
            connectionState = .connected
            monitor = SessionFileMonitor { [weak self] in
                Task { @MainActor in self?.scheduleRefresh() }
            }
            monitor?.start(path: URL(fileURLWithPath: codexHome).appendingPathComponent("sessions").path)
            await refresh(codexHome: codexHome)
            await refreshAccount()
            await requestNotificationPermission()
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
            let response = try await appServer.account()
            let connected = response["account"] != nil && response["account"] != .null
            var updated = AccountSummary()
            updated.connected = connected
            updated.detail = connected ? "ChatGPT/Codex authorization active" : "Sign in to Codex"
            if let limits = try? await appServer.rateLimits() {
                updated.rateLimitUsedPercent = limits["rateLimits"]?["primary"]?["usedPercent"]?.intValue
            }
            account = updated
        } catch {
            account.detail = error.localizedDescription
        }
    }

    func severity(for session: CodexSession) -> SessionSeverity {
        session.severity(warningBytes: warningBytes, actionBytes: actionBytes)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = enabled
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            errorMessage = "Could not update launch at login: \(error.localizedDescription)"
        }
    }

    func history(for threadID: String) -> [SizeSnapshot] {
        histories[threadID] ?? []
    }

    func scan(_ session: CodexSession) async {
        scanProgress = 0
        scanRecords = 0
        scanReport = nil
        do {
            let report = try await scanner.scan(path: session.rolloutPath) { [weak self] fraction, records in
                await MainActor.run {
                    self?.scanProgress = fraction
                    self?.scanRecords = records
                }
            }
            scanReport = report
            scanProgress = nil
        } catch {
            errorMessage = error.localizedDescription
            scanProgress = nil
        }
    }

    func generateHandoff(for session: CodexSession) async {
        guard let report = scanReport, report.sourcePath == session.rolloutPath else {
            errorMessage = "Scan this session first."
            return
        }
        handoffArtifact = nil
        handoffMarkdown = ""
        handoffCurrent = 0
        handoffTotal = 0
        do {
            let artifact = try await handoffEngine.generate(report: report, session: session) { [weak self] phase, current, total in
                await MainActor.run {
                    self?.handoffPhase = phase
                    self?.handoffCurrent = current
                    self?.handoffTotal = total
                    self?.handoffProgress = total > 1 ? "\(current) of \(total)" : ""
                }
            }
            handoffArtifact = artifact
            handoffMarkdown = artifact.markdown
            currentTask = extractNextStep(from: artifact.markdown)
            handoffPhase = .ready
        } catch {
            handoffPhase = .idle
            errorMessage = error.localizedDescription
        }
    }

    func createNewSession(from session: CodexSession) async {
        guard let artifact = handoffArtifact else { return }
        do {
            let receipt = try await rollover.create(
                source: session,
                artifact: artifact,
                editedMarkdown: handoffMarkdown,
                currentTask: currentTask
            ) { [weak self] phase in
                await MainActor.run { self?.rolloverPhase = phase }
            }
            rolloverReceipt = receipt
            rolloverPhase = .ready
            await refresh()
        } catch {
            rolloverPhase = .idle
            errorMessage = error.localizedDescription
        }
    }

    func archiveSource() async {
        guard let receipt = rolloverReceipt, let artifact = handoffArtifact else { return }
        rolloverPhase = .archiving
        do {
            rolloverReceipt = try await rollover.archiveSource(receipt, artifact: artifact)
            rolloverPhase = .ready
            await refresh()
        } catch {
            rolloverPhase = .ready
            errorMessage = error.localizedDescription
        }
    }

    func unarchiveSource() async {
        guard let receipt = rolloverReceipt, let artifact = handoffArtifact else { return }
        do {
            rolloverReceipt = try await rollover.unarchiveSource(receipt, artifact: artifact)
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func extractNextStep(from markdown: String) -> String {
        guard let start = markdown.range(of: "## Точный следующий шаг") else { return "" }
        let tail = markdown[start.upperBound...]
        let end = tail.range(of: "\n## ")?.lowerBound ?? tail.endIndex
        return tail[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func refresh(codexHome: String) async {
        do {
            let loaded = try await repository.load(codexHome: codexHome)
            sessions = loaded
            try await metrics.record(loaded)
            if let selectedSessionID {
                histories[selectedSessionID] = try await metrics.history(threadID: selectedSessionID)
            }
            if selectedSessionID == nil { selectedSessionID = visibleSessions.first?.id }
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

    private func requestNotificationPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    private func notifyIfNeeded(_ sessions: [CodexSession]) async {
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
}
