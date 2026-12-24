import AppKit
import Foundation

@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    static let repoOwner = "creatorjosephkr"
    static let repoName = "dami"
    static let releasesPageURL = URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases/latest")!
    static let blogDownloadURL = URL(string: "https://blog.naver.com/josephk1010/224525763842")!
    private static let latestAPIURL = URL(string: "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases/latest")!

    @Published var isChecking = false
    @Published var hasUpdate = false
    @Published var latestVersion: String?
    @Published var releaseURL: URL = releasesPageURL
    @Published var releaseNotes: String = ""
    @Published var statusText: String = ""

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.3.1"
    }

    private struct GitHubRelease: Decodable {
        let tag_name: String
        let html_url: String
        let body: String?
    }

    func checkForUpdates(silent: Bool = false) {
        guard !isChecking else { return }
        isChecking = true
        if !silent {
            statusText = "업데이트 확인 중..."
        }

        var request = URLRequest(url: Self.latestAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Dami/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12

        Task {
            defer { self.isChecking = false }
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else { return }
                guard (200...299).contains(http.statusCode) else {
                    if !silent {
                        self.statusText = "릴리즈 정보를 불러오지 못했습니다 (HTTP \(http.statusCode))."
                    }
                    return
                }
                let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
                let remoteVer = Self.normalizeVersion(release.tag_name)
                let localVer = Self.normalizeVersion(self.currentVersion)
                self.latestVersion = remoteVer
                self.releaseURL = Self.validatedReleaseURL(from: release.html_url)
                self.releaseNotes = release.body ?? ""

                if Self.isVersion(remoteVer, newerThan: localVer) {
                    self.hasUpdate = true
                    self.statusText = "새 버전 v\(remoteVer)을 사용할 수 있습니다."
                    self.presentUpdateAlert(version: remoteVer, url: self.releaseURL)
                } else {
                    self.hasUpdate = false
                    self.statusText = "최신 버전(v\(localVer))을 사용 중입니다."
                    if !silent {
                        self.presentUpToDateAlert(version: localVer)
                    }
                }
            } catch {
                if !silent {
                    self.statusText = "업데이트 확인 실패: \(error.localizedDescription)"
                }
            }
        }
    }

    func openReleasePage() {
        NSWorkspace.shared.open(Self.validatedReleaseURL(from: releaseURL.absoluteString))
    }

    private static func validatedReleaseURL(from raw: String) -> URL {
        guard let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              url.path.lowercased().hasPrefix("/\(repoOwner.lowercased())/\(repoName.lowercased())/") else {
            return releasesPageURL
        }
        return url
    }

    private func presentUpdateAlert(version: String, url: URL) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "담이 (Dami) v\(version) 업데이트 가능"
        alert.informativeText = "현재 버전: v\(currentVersion)\n최신 버전: v\(version)\n\n원하는 경로에서 새 버전을 내려받으실 수 있습니다."
        alert.addButton(withTitle: "개발자 블로그에서 다운로드 하기")
        alert.addButton(withTitle: "깃허브 저장소에서 다운로드 하기")
        let laterButton = alert.addButton(withTitle: "나중에")
        laterButton.keyEquivalent = "\u{1b}"
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            NSWorkspace.shared.open(Self.blogDownloadURL)
            NSApp.terminate(nil)
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(url)
            NSApp.terminate(nil)
        default:
            break
        }
    }

    private func presentUpToDateAlert(version: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "최신 버전입니다"
        alert.informativeText = "담이 (Dami) v\(version)을 사용 중입니다."
        alert.addButton(withTitle: "확인")
        alert.runModal()
    }

    private static func normalizeVersion(_ raw: String) -> String {
        var v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.hasPrefix("v") || v.hasPrefix("V") {
            v.removeFirst()
        }
        return v
    }

    private static func isVersion(_ remote: String, newerThan local: String) -> Bool {
        let rParts = remote.split(separator: ".").map { Int($0) ?? 0 }
        let lParts = local.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(rParts.count, lParts.count)
        for i in 0..<count {
            let rv = i < rParts.count ? rParts[i] : 0
            let lv = i < lParts.count ? lParts[i] : 0
            if rv != lv { return rv > lv }
        }
        return false
    }
}
