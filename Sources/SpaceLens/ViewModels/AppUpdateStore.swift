import Foundation
import Observation

/// Reads the latest published SpaceLens release.
protocol ReleaseFetching: Sendable {
    /// Throws an ``UpdateCheckFailure``.
    func latestRelease() async throws -> GitHubRelease
}

/// Checks GitHub for a newer SpaceLens and decides which update notice to show.
///
/// It only reads release information: it never downloads or installs anything.
/// Choices are kept in SpaceLens' own preferences, so Reset SpaceLens clears them.
@MainActor
@Observable
final class AppUpdateStore {
    static let automaticChecksKey = "updates.automaticChecks"
    static let lastCheckKey = "updates.lastCheckDate"
    static let skippedVersionKey = "updates.skippedVersion"

    private(set) var banner: UpdateBanner?
    private(set) var isChecking = false
    private(set) var automaticChecks: AutomaticUpdateChecks?
    /// Whether installing a newer build removes Full Disk Access, so the notice says to add it again.
    let remindsAboutFullDiskAccess: Bool

    /// The check in flight, if any. Tests await it.
    @ObservationIgnored private(set) var checkTask: Task<Void, Never>?
    @ObservationIgnored private var isCurrentCheckManual = false
    @ObservationIgnored private var dismissTask: Task<Void, Never>?
    @ObservationIgnored private let fetcher: any ReleaseFetching
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let currentVersion: AppVersion?
    @ObservationIgnored private let architecture: String
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let openURL: (URL) -> Void
    @ObservationIgnored private let upToDateDisplayDuration: Duration

    init(
        fetcher: any ReleaseFetching,
        defaults: UserDefaults = .standard,
        currentVersion: AppVersion? = AppVersion.packagedApp(),
        architecture: String = AppRelease.currentArchitecture,
        remindsAboutFullDiskAccess: Bool,
        now: @escaping () -> Date = Date.init,
        openURL: @escaping (URL) -> Void,
        upToDateDisplayDuration: Duration = .seconds(4)
    ) {
        self.fetcher = fetcher
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.architecture = architecture
        self.remindsAboutFullDiskAccess = remindsAboutFullDiskAccess
        self.now = now
        self.openURL = openURL
        self.upToDateDisplayDuration = upToDateDisplayDuration
        automaticChecks = defaults.string(forKey: Self.automaticChecksKey).flatMap(AutomaticUpdateChecks.init)
    }

    /// Only a packaged app with a version number can compare itself with a release.
    var canCheck: Bool { currentVersion != nil }

    /// Called at launch and whenever SpaceLens comes to the front.
    func applicationBecameActive() {
        guard canCheck else { return }
        switch automaticChecks {
        case nil:
            if banner == nil { show(.askAboutAutomaticChecks) }
        case .on:
            checkIfDue()
        case .off:
            break
        }
    }

    func allowAutomaticChecks() {
        setAutomaticChecks(true)
    }

    func declineAutomaticChecks() {
        setAutomaticChecks(false)
    }

    /// The menu's checkmark item and the first-launch question both end here.
    func setAutomaticChecks(_ isEnabled: Bool) {
        let value: AutomaticUpdateChecks = isEnabled ? .on : .off
        automaticChecks = value
        defaults.set(value.rawValue, forKey: Self.automaticChecksKey)
        if banner == .askAboutAutomaticChecks { show(nil) }
        if isEnabled { checkIfDue() }
    }

    /// Check for Updates… from the menu: always checks, and shows every outcome.
    func checkNow() {
        guard canCheck else { return }
        if banner == .askAboutAutomaticChecks { show(nil) }
        startCheck(isManual: true)
    }

    /// Opens the disk image in the browser, or the release page when there is none for this Mac.
    func download() {
        guard case let .available(release, _) = banner else { return }
        openURL(release.downloadURL ?? release.pageURL)
        show(nil)
    }

    /// Opens the release page. The notice stays so Download is still one click away.
    func openReleaseNotes() {
        guard case let .available(release, _) = banner else { return }
        openURL(release.pageURL)
    }

    /// Hides this version from automatic checks until a newer one is published.
    func skipOfferedVersion() {
        guard case let .available(release, _) = banner else { return }
        defaults.set(release.version.description, forKey: Self.skippedVersionKey)
        show(nil)
    }

    /// Hides the notice. An offered update returns at the next daily check.
    func dismiss() {
        show(nil)
    }

    private func checkIfDue() {
        let lastCheck = defaults.object(forKey: Self.lastCheckKey) as? Date
        guard UpdateCheckPolicy.isAutomaticCheckDue(lastCheck: lastCheck, now: now()) else { return }
        startCheck(isManual: false)
    }

    private func startCheck(isManual: Bool) {
        guard currentVersion != nil else { return }
        if checkTask != nil {
            // A menu check that arrives during an automatic one reports that check's outcome.
            isCurrentCheckManual = isCurrentCheckManual || isManual
            return
        }
        isCurrentCheckManual = isManual
        isChecking = true
        // Every attempt counts, so a failed automatic check waits a day instead of retrying on each activation.
        defaults.set(now(), forKey: Self.lastCheckKey)

        let fetcher = fetcher
        checkTask = Task { [weak self] in
            let outcome: Result<GitHubRelease, UpdateCheckFailure>
            do {
                outcome = .success(try await fetcher.latestRelease())
            } catch {
                outcome = .failure(error as? UpdateCheckFailure ?? .unreachable)
            }
            self?.finishCheck(outcome)
        }
    }

    private func finishCheck(_ outcome: Result<GitHubRelease, UpdateCheckFailure>) {
        let isManual = isCurrentCheckManual
        checkTask = nil
        isCurrentCheckManual = false
        isChecking = false
        guard let currentVersion else { return }

        switch outcome {
        case let .success(gitHubRelease):
            let skippedVersion = defaults.string(forKey: Self.skippedVersionKey).flatMap(AppVersion.init)
            if let release = AppRelease(gitHubRelease: gitHubRelease, architecture: architecture),
               UpdateCheckPolicy.offers(
                   release,
                   to: currentVersion,
                   skippedVersion: skippedVersion,
                   isManualCheck: isManual
               ) {
                show(.available(release, currentVersion: currentVersion))
            } else if isManual {
                show(.upToDate(currentVersion))
            }
        case let .failure(failure):
            if isManual { show(.checkFailed(failure)) }
        }
    }

    private func show(_ newBanner: UpdateBanner?) {
        dismissTask?.cancel()
        dismissTask = nil
        banner = newBanner
        guard case .upToDate = newBanner else { return }
        let duration = upToDateDisplayDuration
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self, case .upToDate = self.banner else { return }
            self.banner = nil
        }
    }
}
