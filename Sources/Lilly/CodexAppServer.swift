import Foundation

actor CodexAppServer {
    private var process: Process?
    private var input: FileHandle?
    private var nextID = 1
    private var continuations: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var turnContinuations: [String: CheckedContinuation<String, Error>] = [:]
    private var completedTurns: [String: Result<String, Error>] = [:]
    private var loginContinuations: [String: CheckedContinuation<Void, Error>] = [:]
    private var completedLogins: [String: Result<Void, Error>] = [:]
    private var readerTask: Task<Void, Never>?
    private var stderrTask: Task<Void, Never>?
    private(set) var codexHome: String?
    private(set) var executableURL: URL?

    deinit {
        readerTask?.cancel()
        stderrTask?.cancel()
        process?.terminate()
    }

    func start() async throws {
        if process?.isRunning == true { return }
        let executable = try Self.discoverExecutable()
        let process = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()

        process.executableURL = executable
        process.arguments = ["app-server", "--stdio"]
        if let customHome = UserDefaults.standard.string(forKey: "customCodexHome"), !customHome.isEmpty {
            var environment = ProcessInfo.processInfo.environment
            environment["CODEX_HOME"] = customHome
            process.environment = environment
        }
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()

        self.process = process
        self.input = stdin.fileHandleForWriting
        self.executableURL = executable

        let outputHandle = stdout.fileHandleForReading
        let server = self
        readerTask = Task.detached {
            do {
                try await Self.readLines(from: outputHandle) { line in
                    await server.receive(line)
                }
            } catch {
                await server.stop(with: error)
            }
        }

        let errorHandle = stderr.fileHandleForReading
        stderrTask = Task.detached {
            do {
                try await Self.readLines(from: errorHandle) { _ in }
            } catch { }
        }

        let initialized = try await request(
            "initialize",
            params: .object([
                "clientInfo": .object([
                    "name": .string("Lilly"),
                    "title": .string("Lilly for Codex"),
                    "version": .string(Self.clientVersion)
                ]),
                "capabilities": .object([:])
            ])
        )
        codexHome = initialized["codexHome"]?.stringValue
        try send(RPCRequest(id: nil, method: "initialized", params: .object([:])))
    }

    private static var clientVersion: String {
        let marketing = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(marketing) (\(build))"
    }

    func account(refreshToken: Bool = false) async throws -> JSONValue {
        try await request("account/read", params: .object(["refreshToken": .bool(refreshToken)]))
    }

    func startChatGPTLogin(method: CodexLoginMethod) async throws -> CodexLoginAttempt {
        let response: JSONValue
        switch method {
        case .browser:
            response = try await request(
                "account/login/start",
                params: .object([
                    "type": .string("chatgpt"),
                    "useHostedLoginSuccessPage": .bool(true),
                    "appBrand": .string("chatgpt")
                ])
            )
        case .deviceCode:
            response = try await request(
                "account/login/start",
                params: .object(["type": .string("chatgptDeviceCode")])
            )
        }
        guard let loginID = response["loginId"]?.stringValue else {
            throw LillyError.invalidResponse("account/login/start did not return a login identifier")
        }
        let urlString = response[method == .browser ? "authUrl" : "verificationUrl"]?.stringValue
        guard let urlString, let url = URL(string: urlString) else {
            throw LillyError.invalidResponse("account/login/start did not return a valid sign-in URL")
        }
        return CodexLoginAttempt(
            id: loginID,
            method: method,
            url: url,
            userCode: response["userCode"]?.stringValue
        )
    }

    func waitForLogin(id: String) async throws {
        if let completed = completedLogins.removeValue(forKey: id) { return try completed.get() }
        return try await withCheckedThrowingContinuation { continuation in
            loginContinuations[id] = continuation
        }
    }

    func cancelLogin(id: String) async throws {
        _ = try await request("account/login/cancel", params: .object(["loginId": .string(id)]))
    }

    func logout() async throws {
        _ = try await request("account/logout", params: .object([:]))
    }

    func rateLimits() async throws -> JSONValue {
        try await request("account/rateLimits/read", params: .object([:]))
    }

    func usage() async throws -> JSONValue {
        try await request("account/usage/read", params: .object([:]))
    }

    func models() async throws -> [CodexModelOption] {
        let response = try await request(
            "model/list",
            params: .object(["includeHidden": .bool(false), "limit": .number(100)])
        )
        return response["data"]?.arrayValue?.compactMap { value in
            guard let id = value["model"]?.stringValue,
                  let displayName = value["displayName"]?.stringValue,
                  let defaultEffort = value["defaultReasoningEffort"]?.stringValue else { return nil }
            let efforts: [CodexModelOption.Effort] = value["supportedReasoningEfforts"]?.arrayValue?.compactMap { effort -> CodexModelOption.Effort? in
                guard let id = effort["reasoningEffort"]?.stringValue else { return nil }
                return CodexModelOption.Effort(
                    id: id,
                    description: effort["description"]?.stringValue ?? ""
                )
            } ?? []
            return CodexModelOption(
                id: id,
                displayName: displayName,
                description: value["description"]?.stringValue ?? "",
                isDefault: value["isDefault"]?.boolValue ?? false,
                defaultEffort: defaultEffort,
                efforts: efforts
            )
        } ?? []
    }

    func listThreads(archived: Bool = false, limit: Int = 200) async throws -> JSONValue {
        try await request(
            "thread/list",
            params: .object([
                "archived": .bool(archived),
                "limit": .number(Double(limit)),
                "sortKey": .string("updated_at"),
                "sortDirection": .string("desc"),
                "useStateDbOnly": .bool(true)
            ])
        )
    }

    func startThread(cwd: String, model: String?, ephemeral: Bool = false) async throws -> JSONValue {
        var params: [String: JSONValue] = [
            "cwd": .string(cwd),
            "ephemeral": .bool(ephemeral),
            "experimentalRawEvents": .bool(false)
        ]
        if let model { params["model"] = .string(model) }
        return try await request("thread/start", params: .object(params))
    }

    func startTurn(
        threadID: String,
        text: String,
        readOnly: Bool = false,
        outputSchema: JSONValue? = nil,
        model: String? = nil,
        effort: String? = nil
    ) async throws -> JSONValue {
        var params: [String: JSONValue] = [
            "threadId": .string(threadID),
            "input": .array([
                .object(["type": .string("text"), "text": .string(text)])
            ])
        ]
        if readOnly {
            params["sandboxPolicy"] = .object(["type": .string("readOnly")])
            params["approvalPolicy"] = .string("never")
        }
        if let outputSchema { params["outputSchema"] = outputSchema }
        if let model { params["model"] = .string(model) }
        if let effort { params["effort"] = .string(effort) }
        return try await request("turn/start", params: .object(params))
    }

    func runTurn(
        threadID: String,
        text: String,
        readOnly: Bool = false,
        outputSchema: JSONValue? = nil,
        model: String? = nil,
        effort: String? = nil
    ) async throws -> String {
        let response = try await startTurn(
            threadID: threadID,
            text: text,
            readOnly: readOnly,
            outputSchema: outputSchema,
            model: model,
            effort: effort
        )
        guard let turnID = response["turn"]?["id"]?.stringValue else {
            throw LillyError.invalidResponse("turn/start did not return an identifier")
        }
        if let completed = completedTurns.removeValue(forKey: turnID) { return try completed.get() }
        return try await withCheckedThrowingContinuation { continuation in
            turnContinuations[turnID] = continuation
        }
    }

    func readThread(threadID: String, includeTurns: Bool = false) async throws -> JSONValue {
        try await request(
            "thread/read",
            params: .object([
                "threadId": .string(threadID),
                "includeTurns": .bool(includeTurns)
            ])
        )
    }

    func shutdown() {
        readerTask?.cancel()
        stderrTask?.cancel()
        try? input?.close()
        if process?.isRunning == true { process?.terminate() }
        stop(with: LillyError.codexStopped)
    }

    private func request(_ method: String, params: JSONValue) async throws -> JSONValue {
        guard process?.isRunning == true else { throw LillyError.codexStopped }
        let id = nextID
        nextID += 1
        return try await withCheckedThrowingContinuation { continuation in
            continuations[id] = continuation
            do {
                try send(RPCRequest(id: id, method: method, params: params))
            } catch {
                continuations.removeValue(forKey: id)
                continuation.resume(throwing: error)
            }
        }
    }

    private func send(_ request: RPCRequest) throws {
        guard let input else { throw LillyError.codexStopped }
        var data = try JSONEncoder().encode(request)
        data.append(0x0A)
        input.write(data)
        Self.debug("sent \(request.method) id=\(request.id.map(String.init) ?? "notification") bytes=\(data.count)")
    }

    private func receive(_ line: String) {
        Self.debug("received bytes=\(line.utf8.count)")
        guard let data = line.data(using: .utf8),
              let response = try? JSONDecoder().decode(RPCResponse.self, from: data) else { return }

        if response.method == "turn/completed", let params = response.params {
            completeTurn(params)
            return
        }

        if response.method == "account/login/completed", let params = response.params {
            completeLogin(params)
            return
        }

        guard let id = response.id,
              let continuation = continuations.removeValue(forKey: id) else { return }

        if let error = response.error {
            continuation.resume(throwing: LillyError.rpc("\(error.message) (\(error.code))"))
        } else if let result = response.result {
            continuation.resume(returning: result)
        } else {
            continuation.resume(throwing: LillyError.invalidResponse("result is missing"))
        }
    }

    private func stop(with error: Error) {
        let pending = continuations.values
        continuations.removeAll()
        for continuation in pending { continuation.resume(throwing: error) }
        let turns = turnContinuations.values
        turnContinuations.removeAll()
        for continuation in turns { continuation.resume(throwing: error) }
        let logins = loginContinuations.values
        loginContinuations.removeAll()
        for continuation in logins { continuation.resume(throwing: error) }
        process = nil
        input = nil
    }

    private func completeLogin(_ params: JSONValue) {
        guard let loginID = params["loginId"]?.stringValue else { return }
        let result: Result<Void, Error>
        if params["success"]?.boolValue == true {
            result = .success(())
        } else {
            result = .failure(LillyError.rpc(params["error"]?.stringValue ?? "Sign-in was not completed"))
        }
        if let continuation = loginContinuations.removeValue(forKey: loginID) {
            continuation.resume(with: result)
        } else {
            completedLogins[loginID] = result
        }
    }

    private func completeTurn(_ params: JSONValue) {
        guard let turn = params["turn"], let turnID = turn["id"]?.stringValue else { return }
        let status = turn["status"]?.stringValue ?? "unknown"
        let result: Result<String, Error>
        if status == "completed" {
            let text = turn["items"]?.arrayValue?
                .compactMap { item -> String? in
                    guard item["type"]?.stringValue == "agentMessage" else { return nil }
                    return item["text"]?.stringValue
                }
                .last
            result = text.map(Result.success) ?? .failure(LillyError.invalidResponse("turn completed without agentMessage"))
        } else {
            let message = turn["error"]?["message"]?.stringValue ?? "status=\(status)"
            result = .failure(LillyError.rpc(message))
        }

        if let continuation = turnContinuations.removeValue(forKey: turnID) {
            continuation.resume(with: result)
        } else {
            completedTurns[turnID] = result
        }
    }

    private static func readLines(
        from handle: FileHandle,
        onLine: @escaping @Sendable (String) async -> Void
    ) async throws {
        var buffer = Data()
        while !Task.isCancelled {
            let chunk = handle.availableData
            guard !chunk.isEmpty else { break }
            debug("read chunk bytes=\(chunk.count)")
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[..<newline]
                buffer.removeSubrange(...newline)
                if let line = String(data: lineData, encoding: .utf8), !line.isEmpty {
                    await onLine(line)
                }
            }
        }
        if !buffer.isEmpty, let line = String(data: buffer, encoding: .utf8) {
            await onLine(line)
        }
    }

    private nonisolated static func debug(_ message: String) {
        guard ProcessInfo.processInfo.environment["LILLY_RPC_DEBUG"] == "1",
              let data = "[Lilly RPC] \(message)\n".data(using: .utf8) else { return }
        try? FileHandle.standardError.write(contentsOf: data)
    }

    static func discoverExecutable() throws -> URL {
        let defaultsPath = UserDefaults.standard.string(forKey: "codexExecutablePath")
        let candidates = [
            defaultsPath,
            "/Applications/ChatGPT.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex"
        ].compactMap { $0 }

        if let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return URL(fileURLWithPath: path)
        }
        throw LillyError.codexNotFound
    }
}
