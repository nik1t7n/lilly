import AppKit
import Combine
import Foundation
import Sparkle

struct SourceVersion: Comparable, Equatable {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: [String]

    init?(_ value: String) {
        let trimmed = value.hasPrefix("v") ? String(value.dropFirst()) : value
        let parts = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard numbers.count == 3,
              let major = Int(numbers[0]),
              let minor = Int(numbers[1]),
              let patch = Int(numbers[2]),
              major >= 0, minor >= 0, patch >= 0 else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
        if parts.count == 2 && parts[1].isEmpty { return nil }
        prerelease = parts.count == 2 ? parts[1].split(separator: ".").map(String.init) : []
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        let left = [lhs.major, lhs.minor, lhs.patch]
        let right = [rhs.major, rhs.minor, rhs.patch]
        if left != right { return left.lexicographicallyPrecedes(right) }
        if lhs.prerelease.isEmpty { return false }
        if rhs.prerelease.isEmpty { return true }
        for (leftPart, rightPart) in zip(lhs.prerelease, rhs.prerelease) where leftPart != rightPart {
            switch (Int(leftPart), Int(rightPart)) {
            case let (.some(leftNumber), .some(rightNumber)): return leftNumber < rightNumber
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return leftPart < rightPart
            }
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}

@MainActor
final class UpdaterController: ObservableObject {
    @Published private(set) var latestSourceTag: String?
    @Published private(set) var sourceStatus = "Signed source releases are checked once a day."
    @Published private(set) var isChecking = false
    @Published private(set) var isInstalling = false

    private enum Channel { case source, sparkle }
    private static let automaticChecksKey = "sourceUpdatesAutomaticallyCheck"
    private static let lastCheckKey = "sourceUpdatesLastCheck"
    private let channel: Channel
    private let sparkle: SPUStandardUpdaterController

    init() {
        channel = Bundle.main.object(forInfoDictionaryKey: "LillyUpdateChannel") as? String == "sparkle"
            ? .sparkle : .source
        sparkle = SPUStandardUpdaterController(
            startingUpdater: channel == .sparkle,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        if UserDefaults.standard.object(forKey: Self.automaticChecksKey) == nil {
            UserDefaults.standard.set(true, forKey: Self.automaticChecksKey)
        }
        if channel == .source,
           automaticallyChecksForUpdates,
           Bundle.main.bundleIdentifier == "com.nik1t7n.Lilly" {
            Task { await checkSourceUpdates(manual: false) }
        }
    }

    var isSourceBuild: Bool { channel == .source }

    var automaticallyChecksForUpdates: Bool {
        get {
            channel == .sparkle
                ? sparkle.updater.automaticallyChecksForUpdates
                : UserDefaults.standard.bool(forKey: Self.automaticChecksKey)
        }
        set {
            objectWillChange.send()
            if channel == .sparkle {
                sparkle.updater.automaticallyChecksForUpdates = newValue
            } else {
                UserDefaults.standard.set(newValue, forKey: Self.automaticChecksKey)
            }
        }
    }

    var canCheckForUpdates: Bool {
        channel == .sparkle ? sparkle.updater.canCheckForUpdates : !isChecking && !isInstalling
    }

    var sourceUpdateAvailable: Bool {
        guard let latestSourceTag,
              let latest = SourceVersion(latestSourceTag),
              let current = SourceVersion(currentVersion) else { return false }
        return latest > current
    }

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    func checkForUpdates() {
        if channel == .sparkle {
            sparkle.checkForUpdates(nil)
        } else {
            Task { await checkSourceUpdates(manual: true) }
        }
    }

    func installSourceUpdate(hasActiveWorkflows: Bool) {
        guard channel == .source, let tag = latestSourceTag, sourceUpdateAvailable else { return }
        guard !hasActiveWorkflows else {
            sourceStatus = "Finish the active scan or handoff before updating."
            return
        }
        guard let resources = Bundle.main.resourceURL,
              FileManager.default.isExecutableFile(atPath: resources.appendingPathComponent("source-update.sh").path),
              FileManager.default.fileExists(atPath: resources.appendingPathComponent("LillyReleaseSigners").path) else {
            sourceStatus = "The source updater is missing. Copy the AI Agent instruction instead."
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [
            resources.appendingPathComponent("source-update.sh").path,
            tag,
            String(ProcessInfo.processInfo.processIdentifier),
            resources.appendingPathComponent("LillyReleaseSigners").path
        ]
        process.terminationHandler = { [weak self] process in
            Task { @MainActor in
                guard let self else { return }
                self.isInstalling = false
                if process.terminationStatus != 0 {
                    self.sourceStatus = "Update failed. Open ~/Library/Logs/Lilly/source-update.log for details."
                }
            }
        }
        do {
            try process.run()
            isInstalling = true
            sourceStatus = "Verifying, testing, and rebuilding Lilly \(tag.dropFirst())…"
        } catch {
            sourceStatus = "Could not start the source update: \(error.localizedDescription)"
        }
    }

    func copyAIUpdateInstruction() {
        let tag = latestSourceTag ?? "the latest signed release tag"
        let instruction = """
        Update Lilly from its signed source release \(tag). Clone https://github.com/nik1t7n/lilly.git into a temporary folder, verify the annotated tag with Resources/LillyReleaseSigners using git verify-tag and the SSH signing backend, check out that exact tag, then run ./Scripts/install-from-source.sh. Keep only /Applications/Lilly.app, do not modify any existing project checkout, and report the build, test, signature, install, and launch results. Fail explicitly if any verification fails.
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(instruction, forType: .string)
        sourceStatus = "AI Agent instruction copied."
    }

    private func checkSourceUpdates(manual: Bool) async {
        guard !isChecking, !isInstalling else { return }
        if !manual,
           let lastCheck = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date,
           Date().timeIntervalSince(lastCheck) < 86_400 { return }

        isChecking = true
        sourceStatus = "Checking signed source releases…"
        defer { isChecking = false }
        do {
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/nik1t7n/lilly/git/matching-refs/tags/v")!)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Lilly/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let refs = try JSONDecoder().decode([GitHubTagReference].self, from: data)
            latestSourceTag = refs
                .compactMap { reference -> (String, SourceVersion)? in
                    let tag = reference.ref.replacingOccurrences(of: "refs/tags/", with: "")
                    return SourceVersion(tag).flatMap { $0.prerelease.isEmpty ? (tag, $0) : nil }
                }
                .max { $0.1 < $1.1 }?.0
            UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
            if sourceUpdateAvailable, let latestSourceTag {
                sourceStatus = "Lilly \(latestSourceTag.dropFirst()) is available. Its tag signature is verified before building."
            } else if latestSourceTag != nil {
                sourceStatus = "Lilly \(currentVersion) is up to date."
            } else {
                sourceStatus = "No signed source releases are published yet."
            }
        } catch {
            sourceStatus = "Could not check source releases: \(error.localizedDescription)"
        }
    }
}

private struct GitHubTagReference: Decodable {
    let ref: String
}
