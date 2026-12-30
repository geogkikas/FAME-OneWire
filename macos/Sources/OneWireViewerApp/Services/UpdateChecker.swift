import AppKit
import CryptoKit
import Foundation

struct AvailableUpdate: Equatable, Sendable {
    let version: String
    let tagName: String
    let zipURL: URL
    let sha256URL: URL?
    let htmlURL: URL
}

@MainActor
enum UpdateChecker {
    private static let releasesURL = URL(string: "https://api.github.com/repos/geogkikas/FAME-OneWire/releases")!

    private struct GitHubRelease: Decodable {
        let tagName: String
        let name: String?
        let htmlUrl: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]

        struct Asset: Decodable {
            let name: String
            let browserDownloadUrl: String

            enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadUrl = "browser_download_url"
            }
        }

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name
            case htmlUrl = "html_url"
            case draft
            case prerelease
            case assets
        }
    }

    static var currentBundleVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.0.0"
    }

    static func fetchLatestUpdate(fallbackVersion: String = "2.0.0") async throws -> AvailableUpdate? {
        let rawCurrent = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? fallbackVersion
        let currentVersion = rawCurrent == "dev" ? fallbackVersion : rawCurrent

        var request = URLRequest(url: releasesURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("FAME-OneWire", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(
                domain: "UpdateChecker",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "GitHub returned status \(http.statusCode)."]
            )
        }

        let releases = try JSONDecoder().decode([GitHubRelease].self, from: data)
        let matching = releases.filter { rel in
            let tag = rel.tagName.lowercased()
            guard !rel.draft, !rel.prerelease else { return false }
            return !tag.contains("classic") && !tag.hasPrefix("windows-v")
        }

        let isMacZip: (GitHubRelease.Asset) -> Bool = { asset in
            let name = asset.name.lowercased()
            return name.hasSuffix("-macos-arm64.zip") || (name.contains("macos") && name.hasSuffix(".zip"))
        }

        guard let latest = matching.first(where: { rel in
            rel.assets.contains(where: isMacZip)
        }) else {
            return nil
        }

        let latestVersion = normalizeVersion(latest.tagName)
        guard isVersion(latestVersion, newerThan: currentVersion) else {
            return nil
        }

        let zipAsset = latest.assets.first(where: isMacZip)
        guard let zipAsset, let zipURL = URL(string: zipAsset.browserDownloadUrl),
              let htmlURL = URL(string: latest.htmlUrl) else {
            return nil
        }

        let shaAsset = latest.assets.first(where: { $0.name == "\(zipAsset.name).sha256" })
        let shaURL = shaAsset.flatMap { URL(string: $0.browserDownloadUrl) }

        return AvailableUpdate(
            version: latestVersion,
            tagName: latest.tagName,
            zipURL: zipURL,
            sha256URL: shaURL,
            htmlURL: htmlURL
        )
    }

    static func downloadAndInstall(
        _ update: AvailableUpdate,
        onProgress: @MainActor (String) -> Void
    ) async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("fame-onewire-update-\(UUID().uuidString)")
        let extractDir = tempDir.appendingPathComponent("extracted")
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

        onProgress("Downloading v\(update.version)…")
        let (zipData, zipResp) = try await URLSession.shared.data(from: update.zipURL)
        if let http = zipResp as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(domain: "UpdateChecker", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "Download failed (HTTP \(http.statusCode))."])
        }
        let zipPath = tempDir.appendingPathComponent("update.zip")
        try zipData.write(to: zipPath, options: .atomic)

        if let shaURL = update.sha256URL {
            onProgress("Verifying SHA-256 checksum…")
            let (shaData, shaResp) = try await URLSession.shared.data(from: shaURL)
            if let http = shaResp as? HTTPURLResponse, http.statusCode != 200 {
                try? fm.removeItem(at: tempDir)
                throw NSError(domain: "UpdateChecker", code: http.statusCode,
                              userInfo: [NSLocalizedDescriptionKey: "Failed to fetch SHA-256 checksum (HTTP \(http.statusCode)). Update aborted."])
            }
            guard let shaText = String(data: shaData, encoding: .utf8),
                  let expectedHex = shaText.split(whereSeparator: { $0.isWhitespace }).first.map({ String($0).lowercased() }),
                  expectedHex.count == 64 else {
                try? fm.removeItem(at: tempDir)
                throw NSError(domain: "UpdateChecker", code: -1,
                              userInfo: [NSLocalizedDescriptionKey: "Invalid SHA-256 checksum file. Update aborted."])
            }
            let actualHex = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
            guard actualHex == expectedHex else {
                try? fm.removeItem(at: tempDir)
                throw NSError(domain: "UpdateChecker", code: -1,
                              userInfo: [NSLocalizedDescriptionKey: "SHA-256 verification failed. Update aborted."])
            }
        }

        onProgress("Extracting update…")
        try await runProcess("/usr/bin/ditto", ["-xk", zipPath.path, extractDir.path])

        let contents = try fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil)
        guard let newApp = contents.first(where: { $0.pathExtension == "app" }) else {
            try? fm.removeItem(at: tempDir)
            throw NSError(domain: "UpdateChecker", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "Downloaded archive did not contain a .app bundle."])
        }

        try? await runProcess("/usr/bin/xattr", ["-cr", newApp.path])

        let currentBundle = Bundle.main.bundleURL
        let targetApp: URL = (currentBundle.pathExtension == "app" && !currentBundle.path.contains("/tmp/"))
            ? currentBundle
            : URL(fileURLWithPath: "/Applications/FAME OneWire.app")

        onProgress("Restarting to apply v\(update.version)…")
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        #!/bin/sh
        PID="$1"
        SRC="$2"
        DST="$3"
        TMP="$4"
        while kill -0 "$PID" 2>/dev/null; do sleep 0.2; done
        rm -rf "$DST"
        ditto "$SRC" "$DST"
        xattr -cr "$DST" 2>/dev/null || true
        open "$DST"
        rm -rf "$TMP"
        """
        let scriptURL = tempDir.appendingPathComponent("apply_update.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [scriptURL.path, "\(pid)", newApp.path, targetApp.path, tempDir.path]
        try helper.run()

        NSApplication.shared.terminate(nil)
    }

    static func checkForUpdates(appName: String, fallbackVersion: String) async {
        let currentVersion = currentBundleVersion
        do {
            guard let latest = try await fetchLatestUpdate(fallbackVersion: fallbackVersion) else {
                showAlert(
                    title: "You're Up to Date",
                    message: "\(appName) v\(currentVersion) is the latest available version."
                )
                return
            }

            let alert = NSAlert()
            alert.messageText = "Update Available: \(appName) v\(latest.version)"
            alert.informativeText = "You are currently running v\(currentVersion). Click Update & Restart to download, verify SHA-256, and install automatically."
            alert.addButton(withTitle: "Update & Restart")
            alert.addButton(withTitle: "Open Releases")
            alert.addButton(withTitle: "Later")
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                try await downloadAndInstall(latest) { _ in }
            } else if response == .alertSecondButtonReturn {
                NSWorkspace.shared.open(latest.htmlURL)
            }
        } catch {
            showAlert(title: "Update Check Failed", message: error.localizedDescription)
        }
    }

    private static func runProcess(_ launchPath: String, _ args: [String]) async throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: launchPath)
        proc.arguments = args
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            proc.terminationHandler = { finished in
                continuation.resume(returning: finished.terminationStatus)
            }
            do {
                try proc.run()
            } catch {
                proc.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
        if status != 0 {
            throw NSError(domain: "UpdateChecker", code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "\(launchPath) exited with status \(status)."])
        }
    }

    private static func normalizeVersion(_ tag: String) -> String {
        var s = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["macos-v", "macos-V", "windows-v", "windows-V", "v", "V"] {
            if s.hasPrefix(prefix) {
                s.removeFirst(prefix.count)
                break
            }
        }
        if let dash = s.firstIndex(of: "-") {
            s = String(s[..<dash])
        }
        return s
    }

    private static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = candidate.split(separator: ".").compactMap { Int($0) }
        let b = normalizeVersion(current).split(separator: ".").compactMap { Int($0) }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let va = i < a.count ? a[i] : 0
            let vb = i < b.count ? b[i] : 0
            if va != vb { return va > vb }
        }
        return false
    }

    private static func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
