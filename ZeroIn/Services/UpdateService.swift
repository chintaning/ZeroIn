import AppKit
import Foundation
import Observation

struct SemanticVersion: Comparable, Equatable, Sendable {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ raw: String) {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        let core = trimmed.split(separator: "-", maxSplits: 1).first.map(String.init) ?? trimmed
        let parts = core.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty else { return nil }

        self.major = parts[0]
        self.minor = parts.count > 1 ? parts[1] : 0
        self.patch = parts.count > 2 ? parts[2] : 0
    }

    var displayString: String {
        "\(major).\(minor).\(patch)"
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

struct AppUpdateInfo: Equatable, Sendable {
    let version: String
    let releaseNotes: String
    let downloadURL: URL
    let publishedAt: Date?
}

enum UpdateCheckState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case updateAvailable(AppUpdateInfo)
    case downloading(AppUpdateInfo)
    case installing(AppUpdateInfo)
    case unconfigured
    case failed(String)
}

@Observable
@MainActor
final class UpdateService {
    static let shared = UpdateService()
    static let defaultSource = "chintaning/ZeroIn"

    enum SettingsKey {
        static let sourceInput = "zeroin.updater.sourceInput"
        static let autoCheck = "zeroin.updater.autoCheck"
        static let lastCheckedAt = "zeroin.updater.lastCheckedAt"
        static let skippedVersion = "zeroin.updater.skippedVersion"
    }

    private let userDefaults: UserDefaults
    private let session: URLSession

    var state: UpdateCheckState = .idle
    var isUpdateSheetPresented = false

    var sourceInput: String {
        didSet {
            userDefaults.set(sourceInput, forKey: SettingsKey.sourceInput)
        }
    }

    var autoCheckEnabled: Bool {
        didSet {
            userDefaults.set(autoCheckEnabled, forKey: SettingsKey.autoCheck)
        }
    }

    var lastCheckedAt: Date? {
        let timestamp = userDefaults.double(forKey: SettingsKey.lastCheckedAt)
        return timestamp > 0 ? Date(timeIntervalSince1970: timestamp) : nil
    }

    var skippedVersion: String? {
        get { userDefaults.string(forKey: SettingsKey.skippedVersion) }
        set {
            if let newValue {
                userDefaults.set(newValue, forKey: SettingsKey.skippedVersion)
            } else {
                userDefaults.removeObject(forKey: SettingsKey.skippedVersion)
            }
        }
    }

    var currentVersionString: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0"
    }

    init(userDefaults: UserDefaults = .standard, session: URLSession = .shared) {
        self.userDefaults = userDefaults
        self.session = session
        let storedSource = userDefaults.string(forKey: SettingsKey.sourceInput)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.sourceInput = storedSource.isEmpty ? Self.defaultSource : storedSource
        if userDefaults.object(forKey: SettingsKey.autoCheck) == nil {
            userDefaults.set(true, forKey: SettingsKey.autoCheck)
        }
        self.autoCheckEnabled = userDefaults.bool(forKey: SettingsKey.autoCheck)
    }

    static func resolveEndpointURL(from rawSource: String) -> URL? {
        let trimmed = rawSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return URL(string: trimmed)
        }

        // Treat `owner/repo` as a GitHub repository slug.
        let cleanedSlug = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parts = cleanedSlug.split(separator: "/")
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            return nil
        }

        return URL(string: "https://api.github.com/repos/\(parts[0])/\(parts[1])/releases/latest")
    }

    static func parseUpdateResponse(data: Data) throws -> AppUpdateInfo {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "ZeroIn.Updater", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid JSON response."])
        }

        // 1. GitHub Releases API format
        if let tagName = json["tag_name"] as? String {
            let cleanVersion = tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            let notes = (json["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            var resolvedURL: URL?
            if let assets = json["assets"] as? [[String: Any]] {
                let preferredAsset = assets.first { asset in
                    guard let name = (asset["name"] as? String)?.lowercased() else { return false }
                    return name.hasSuffix(".dmg") || name.hasSuffix(".zip") || name.hasSuffix(".pkg")
                }
                if let urlStr = preferredAsset?["browser_download_url"] as? String {
                    resolvedURL = URL(string: urlStr)
                }
            }
            if resolvedURL == nil, let htmlURL = json["html_url"] as? String {
                resolvedURL = URL(string: htmlURL)
            }
            guard let downloadURL = resolvedURL else {
                throw NSError(domain: "ZeroIn.Updater", code: 2, userInfo: [NSLocalizedDescriptionKey: "Release is missing a download URL."])
            }

            let publishedAt: Date? = (json["published_at"] as? String).flatMap {
                ISO8601DateFormatter().date(from: $0)
            }

            return AppUpdateInfo(
                version: cleanVersion,
                releaseNotes: notes,
                downloadURL: downloadURL,
                publishedAt: publishedAt
            )
        }

        // 2. Simple custom JSON feed format: { "version": "1.1.0", "notes": "...", "downloadURL": "https://..." }
        if let version = json["version"] as? String,
           let urlString = json["downloadURL"] as? String,
           let downloadURL = URL(string: urlString) {
            let notes = (json["notes"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let cleanVersion = version.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            return AppUpdateInfo(
                version: cleanVersion,
                releaseNotes: notes,
                downloadURL: downloadURL,
                publishedAt: nil
            )
        }

        throw NSError(domain: "ZeroIn.Updater", code: 3, userInfo: [NSLocalizedDescriptionKey: "Unrecognized update feed format."])
    }

    func checkOnLaunchIfNeeded() {
        guard autoCheckEnabled else { return }
        guard Self.resolveEndpointURL(from: sourceInput) != nil else { return }
        if let lastCheckedAt, Date().timeIntervalSince(lastCheckedAt) < 24 * 60 * 60 {
            return
        }
        Task {
            await checkForUpdates(userInitiated: false)
        }
    }

    func checkForUpdates(userInitiated: Bool) async {
        guard let url = Self.resolveEndpointURL(from: sourceInput) else {
            state = .unconfigured
            if userInitiated {
                isUpdateSheetPresented = true
            }
            return
        }

        state = .checking
        if userInitiated {
            isUpdateSheetPresented = true
        }

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ZeroIn/\(currentVersionString)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw NSError(
                    domain: "ZeroIn.Updater",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "Server returned HTTP \(http.statusCode)."]
                )
            }

            let info = try Self.parseUpdateResponse(data: data)
            userDefaults.set(Date().timeIntervalSince1970, forKey: SettingsKey.lastCheckedAt)

            let currentSemVer = SemanticVersion(currentVersionString) ?? SemanticVersion("1.0.0")!
            let remoteSemVer = SemanticVersion(info.version)

            if let remoteSemVer, remoteSemVer > currentSemVer {
                if !userInitiated && skippedVersion == info.version {
                    state = .upToDate(currentVersion: currentVersionString)
                    return
                }
                state = .updateAvailable(info)
                isUpdateSheetPresented = true
            } else {
                state = .upToDate(currentVersion: currentVersionString)
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func skipVersion(_ version: String) {
        skippedVersion = version
        isUpdateSheetPresented = false
    }

    func openDownload(_ info: AppUpdateInfo) {
        NSWorkspace.shared.open(info.downloadURL)
        isUpdateSheetPresented = false
    }

    /// Downloads the `.zip` or `.dmg` release, replaces the running `.app` bundle, removes the old version, and relaunches.
    /// SwiftData & UserDefaults live outside the `.app` bundle and are preserved automatically.
    func downloadAndInstall(_ info: AppUpdateInfo) async {
        let lowerPath = info.downloadURL.path.lowercased()
        let isArchive = lowerPath.hasSuffix(".zip") || lowerPath.hasSuffix(".dmg")
        guard isArchive else {
            openDownload(info)
            return
        }

        state = .downloading(info)

        do {
            let (downloadedTempURL, response) = try await session.download(from: info.downloadURL)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw NSError(
                    domain: "ZeroIn.Updater",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "Download failed with HTTP \(http.statusCode)."]
                )
            }

            state = .installing(info)

            let fileManager = FileManager.default
            let stagingDir = fileManager.temporaryDirectory.appendingPathComponent("ZeroInUpdate-\(UUID().uuidString)")
            try fileManager.createDirectory(at: stagingDir, withIntermediateDirectories: true)

            let archiveExt = lowerPath.hasSuffix(".dmg") ? "dmg" : "zip"
            let archiveURL = stagingDir.appendingPathComponent("ZeroInUpdate.\(archiveExt)")
            if fileManager.fileExists(atPath: archiveURL.path) {
                try fileManager.removeItem(at: archiveURL)
            }
            try fileManager.moveItem(at: downloadedTempURL, to: archiveURL)

            let currentAppURL = Bundle.main.bundleURL
            guard currentAppURL.pathExtension == "app" else {
                throw NSError(
                    domain: "ZeroIn.Updater",
                    code: 10,
                    userInfo: [NSLocalizedDescriptionKey: "In-place install is only supported when running as a .app bundle."]
                )
            }

            let pid = ProcessInfo.processInfo.processIdentifier
            let scriptURL = stagingDir.appendingPathComponent("install_update.sh")
            let scriptContent = Self.buildInstallScript(
                pid: pid,
                archivePath: archiveURL.path,
                isDMG: archiveExt == "dmg",
                stagingPath: stagingDir.path,
                targetAppPath: currentAppURL.path
            )
            try scriptContent.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", "nohup \(Self.shellQuote(scriptURL.path)) >/tmp/zeroin-update.log 2>&1 </dev/null &"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()

            // Dismiss the sheet first so AppKit doesn't block NSApp.terminate(nil) with an active modal sheet.
            isUpdateSheetPresented = false

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                NSApplication.shared.terminate(nil)
                // Fallback in case AppKit defers termination in an LSUIElement/menu bar run loop.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    exit(0)
                }
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private static func buildInstallScript(
        pid: Int32,
        archivePath: String,
        isDMG: Bool,
        stagingPath: String,
        targetAppPath: String
    ) -> String {
        let escapedArchive = shellQuote(archivePath)
        let escapedStaging = shellQuote(stagingPath)
        let escapedTarget = shellQuote(targetAppPath)

        let waitForExit = """
        WAIT_COUNT=0
        while kill -0 \(pid) 2>/dev/null; do
          sleep 0.2
          WAIT_COUNT=$((WAIT_COUNT + 1))
          if [ "$WAIT_COUNT" -ge 25 ]; then
            kill -9 \(pid) 2>/dev/null || true
            break
          fi
        done
        sleep 0.2
        """

        if isDMG {
            return """
            #!/bin/bash
            set -e
            \(waitForExit)
            MOUNT_POINT=\(escapedStaging)/mnt
            mkdir -p "$MOUNT_POINT"
            hdiutil attach \(escapedArchive) -nobrowse -quiet -mountpoint "$MOUNT_POINT"
            NEW_APP=$(find "$MOUNT_POINT" -maxdepth 2 -name "*.app" -print -quit)
            if [ -n "$NEW_APP" ]; then
              rm -rf \(escapedTarget)
              ditto "$NEW_APP" \(escapedTarget)
              xattr -dr com.apple.quarantine \(escapedTarget) 2>/dev/null || true
            fi
            hdiutil detach "$MOUNT_POINT" -quiet || true
            rm -rf \(escapedStaging)
            open -n \(escapedTarget)
            """
        } else {
            return """
            #!/bin/bash
            set -e
            \(waitForExit)
            EXTRACT_DIR=\(escapedStaging)/extracted
            mkdir -p "$EXTRACT_DIR"
            ditto -xk \(escapedArchive) "$EXTRACT_DIR"
            NEW_APP=$(find "$EXTRACT_DIR" -maxdepth 3 -name "*.app" -print -quit)
            if [ -n "$NEW_APP" ]; then
              rm -rf \(escapedTarget)
              ditto "$NEW_APP" \(escapedTarget)
              xattr -dr com.apple.quarantine \(escapedTarget) 2>/dev/null || true
            fi
            rm -rf \(escapedStaging)
            open -n \(escapedTarget)
            """
        }
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
