import Foundation

/// A release version such as `1.5.1`, read from a version string or a tag like `v1.5.1`.
///
/// Trailing zeros do not matter, so `1.6` equals `1.6.0`. Pre-release suffixes such as
/// `1.6.0-beta` are not read, so such releases are never offered.
struct AppVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    /// The version as written, without a leading `v`.
    let description: String
    private let components: [Int]

    init?(_ text: String) {
        var trimmed = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if trimmed.first == "v" || trimmed.first == "V" {
            trimmed = trimmed.dropFirst()
        }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return nil }

        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 6, part.allSatisfy(\.isASCIIDigit), let number = Int(part) else {
                return nil
            }
            numbers.append(number)
        }
        while numbers.count > 1, numbers.last == 0 {
            numbers.removeLast()
        }
        description = String(trimmed)
        components = numbers
    }

    static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        lhs.components == rhs.components
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(components)
    }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0..<count {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    /// The version of a packaged SpaceLens app, or `nil` when running outside an `.app`
    /// bundle (`swift run`, XCTest), so development builds never check for updates.
    static func packagedApp(bundle: Bundle = .main) -> AppVersion? {
        guard bundle.bundleURL.pathExtension == "app",
              let text = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
            return nil
        }
        return AppVersion(text)
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}

/// The parts of GitHub's "latest release" reply that SpaceLens reads.
struct GitHubRelease: Decodable, Sendable {
    struct Asset: Decodable, Sendable {
        let name: String
        let browserDownloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    let tagName: String
    let htmlURL: URL
    let draft: Bool?
    let prerelease: Bool?
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case draft
        case prerelease
        case assets
    }
}

/// A published SpaceLens release that can be offered to the user.
struct AppRelease: Equatable, Sendable {
    let version: AppVersion
    /// The GitHub release page, with release notes and install steps.
    let pageURL: URL
    /// The disk image for this Mac's processor, when the release has one.
    let downloadURL: URL?

    /// The processor name used in release file names, such as `SpaceLens-1.5.1-macos-arm64.dmg`.
    static var currentArchitecture: String {
        #if arch(arm64)
        "arm64"
        #elseif arch(x86_64)
        "x86_64"
        #else
        "unknown"
        #endif
    }

    /// Reads a GitHub release, or returns `nil` when it is a draft, a pre-release,
    /// has a tag that is not a plain version, or links outside GitHub.
    init?(gitHubRelease release: GitHubRelease, architecture: String = AppRelease.currentArchitecture) {
        guard release.draft != true,
              release.prerelease != true,
              let version = AppVersion(release.tagName),
              Self.isGitHubPage(release.htmlURL) else {
            return nil
        }
        let suffix = "-macos-\(architecture).dmg".lowercased()
        let diskImages = release.assets.filter { asset in
            let name = asset.name.lowercased()
            return name.hasPrefix("spacelens-") && name.hasSuffix(suffix) && Self.isGitHubPage(asset.browserDownloadURL)
        }
        let preferred = diskImages.first { $0.name.lowercased() == "spacelens-\(version.description)\(suffix)" }
        self.version = version
        pageURL = release.htmlURL
        downloadURL = (preferred ?? diskImages.first)?.browserDownloadURL
    }

    init(version: AppVersion, pageURL: URL, downloadURL: URL?) {
        self.version = version
        self.pageURL = pageURL
        self.downloadURL = downloadURL
    }

    /// Only HTTPS links on github.com are opened from an update notice.
    private static func isGitHubPage(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "github.com"
    }
}

/// Why an update check did not get an answer.
enum UpdateCheckFailure: Error, Equatable, Sendable {
    /// No connection, a timeout, or another network error.
    case unreachable
    /// GitHub refused the request because too many came from this network.
    case rateLimited
    /// GitHub answered with something SpaceLens could not read.
    case unreadableResponse
}

/// The answer to "Check for updates automatically?". No stored value means it was not asked yet.
enum AutomaticUpdateChecks: String, Sendable {
    case on
    case off
}

/// When SpaceLens checks, and which releases it offers.
enum UpdateCheckPolicy {
    /// Automatic checks run at most once in this interval.
    static let automaticCheckInterval: TimeInterval = 24 * 60 * 60

    static func isAutomaticCheckDue(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        // A clock set back to before the last check must not block checks until it catches up.
        return now < lastCheck || now.timeIntervalSince(lastCheck) >= automaticCheckInterval
    }

    /// A manual check offers any newer release; an automatic check also respects a skipped version.
    static func offers(
        _ release: AppRelease,
        to currentVersion: AppVersion,
        skippedVersion: AppVersion?,
        isManualCheck: Bool
    ) -> Bool {
        guard release.version > currentVersion else { return false }
        if !isManualCheck, let skippedVersion, release.version <= skippedVersion {
            return false
        }
        return true
    }
}

/// The notice shown at the top of the page area.
enum UpdateBanner: Equatable, Sendable {
    /// Asked once, before any automatic check.
    case askAboutAutomaticChecks
    case available(AppRelease, currentVersion: AppVersion)
    /// Only after a check from the menu.
    case upToDate(AppVersion)
    /// Only after a check from the menu.
    case checkFailed(UpdateCheckFailure)

    var title: String {
        switch self {
        case .askAboutAutomaticChecks:
            "Check for updates automatically?"
        case let .available(release, _):
            "SpaceLens \(release.version) is available"
        case .upToDate:
            "SpaceLens is up to date"
        case .checkFailed:
            "Couldn't check for updates"
        }
    }

    /// - Parameter remindsAboutFullDiskAccess: Whether installing a new build removes Full Disk Access,
    ///   which happens unless this copy is signed with a Developer ID.
    func message(remindsAboutFullDiskAccess: Bool) -> String {
        switch self {
        case .askAboutAutomaticChecks:
            return "Once a day, SpaceLens asks GitHub for its latest version number. "
                + "No information about your files is sent."
        case let .available(_, currentVersion):
            let installed = "You have \(currentVersion)."
            return remindsAboutFullDiskAccess
                ? installed + " After installing, add SpaceLens to Full Disk Access again."
                : installed
        case let .upToDate(version):
            return "\(version) is the latest version."
        case .checkFailed(.unreachable):
            return "SpaceLens couldn't reach GitHub. Check your internet connection and try again."
        case .checkFailed(.rateLimited):
            return "GitHub is limiting requests from your network. Try again in a while."
        case .checkFailed(.unreadableResponse):
            return "GitHub sent a reply SpaceLens couldn't read. Try again later."
        }
    }

    var isWarning: Bool {
        if case .checkFailed = self { return true }
        return false
    }
}
