import AppKit
import Foundation

@MainActor
enum UpdateChecker {
    private static let releasesURL = URL(string: "https://api.github.com/repos/geogkikas/OneWireViewer_MacOS/releases")!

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

    static func checkForUpdates(appName: String, isClassic: Bool, fallbackVersion: String) async {
        let currentVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? fallbackVersion

        var request = URLRequest(url: releasesURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 10

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                showAlert(
                    title: "Unable to Check for Updates",
                    message: "GitHub returned status \(http.statusCode). Make sure the repository is public and you have an internet connection."
                )
                return
            }

            let releases = try JSONDecoder().decode([GitHubRelease].self, from: data)
            let matching = releases.filter { rel in
                !rel.draft && !rel.prerelease && (isClassic ? rel.tagName.lowercased().contains("classic") : !rel.tagName.lowercased().contains("classic"))
            }

            guard let latest = matching.first else {
                showAlert(
                    title: "You're Up to Date",
                    message: "\(appName) v\(currentVersion) is the latest available version."
                )
                return
            }

            let latestVersion = normalizeVersion(latest.tagName)
            if isVersion(latestVersion, newerThan: currentVersion) {
                let downloadTarget = latest.assets.first(where: { $0.name.hasSuffix(".zip") })?.browserDownloadUrl ?? latest.htmlUrl
                let alert = NSAlert()
                alert.messageText = "Update Available: \(appName) v\(latestVersion)"
                alert.informativeText = "You are currently running v\(currentVersion). Download the latest release zip, replace the app in /Applications, and run xattr -cr if prompted."
                alert.addButton(withTitle: "Download Update")
                alert.addButton(withTitle: "Later")
                if alert.runModal() == .alertFirstButtonReturn, let url = URL(string: downloadTarget) {
                    NSWorkspace.shared.open(url)
                }
            } else {
                showAlert(
                    title: "You're Up to Date",
                    message: "\(appName) v\(currentVersion) is the latest available version."
                )
            }
        } catch {
            showAlert(
                title: "Update Check Failed",
                message: error.localizedDescription
            )
        }
    }

    private static func normalizeVersion(_ tag: String) -> String {
        var s = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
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
