import AppKit
import Foundation
import Security

/// Reads the latest SpaceLens release from GitHub. This is the only network request SpaceLens makes.
///
/// The request carries no token or cookies, only a user-agent naming SpaceLens and its version,
/// which GitHub requires. Drafts and pre-releases are never returned as the latest release.
struct GitHubReleaseFetcher: ReleaseFetching {
    static let latestReleaseURL = URL(
        string: "https://api.github.com/repos/stefanovskyi/disk_inspection/releases/latest"
    )!
    /// GitHub's reply is a few kilobytes; anything far larger is not a release.
    static let maximumResponseBytes = 2 * 1_024 * 1_024

    let userAgent: String

    init(version: AppVersion? = AppVersion.packagedApp()) {
        userAgent = "SpaceLens/\(version?.description ?? "development")"
    }

    func latestRelease() async throws -> GitHubRelease {
        var request = URLRequest(
            url: Self.latestReleaseURL,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 15
        )
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw UpdateCheckFailure.unreachable
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw UpdateCheckFailure.unreadableResponse
        }
        switch status {
        case 200:
            break
        case 403, 429:
            throw UpdateCheckFailure.rateLimited
        default:
            throw UpdateCheckFailure.unreadableResponse
        }
        guard data.count <= Self.maximumResponseBytes,
              let release = try? JSONDecoder().decode(GitHubRelease.self, from: data) else {
            throw UpdateCheckFailure.unreadableResponse
        }
        return release
    }
}

/// How the running copy of SpaceLens is signed.
enum AppSigning {
    /// macOS ties Full Disk Access to the app's signature. Only a Developer ID signature, which
    /// carries a Team ID, lets a newer build keep it; ad-hoc and self-signed builds lose it.
    static func newBuildsKeepFullDiskAccess() -> Bool {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &information
        ) == errSecSuccess,
            let dictionary = information as? [String: Any] else {
            return false
        }
        let teamIdentifier = dictionary[kSecCodeInfoTeamIdentifier as String] as? String
        return teamIdentifier?.isEmpty == false
    }
}

extension AppUpdateStore {
    /// The store used by the app: GitHub, standard preferences, and the default browser.
    static func live() -> AppUpdateStore {
        AppUpdateStore(
            fetcher: GitHubReleaseFetcher(),
            remindsAboutFullDiskAccess: !AppSigning.newBuildsKeepFullDiskAccess(),
            openURL: { NSWorkspace.shared.open($0) }
        )
    }
}
