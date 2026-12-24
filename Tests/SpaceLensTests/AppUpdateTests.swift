import Foundation
import XCTest
@testable import SpaceLens

final class AppVersionTests: XCTestCase {
    func testReadsTagsAndIgnoresTrailingZeros() throws {
        let tagged = try XCTUnwrap(AppVersion("v1.5.1"))
        XCTAssertEqual(tagged, AppVersion("1.5.1"))
        XCTAssertEqual(tagged.description, "1.5.1")
        XCTAssertEqual(AppVersion("1.6"), AppVersion("1.6.0"))
        XCTAssertEqual(Set([AppVersion("2"), AppVersion("2.0.0")]).count, 1)
    }

    func testComparesComponentsNumerically() throws {
        XCTAssertLessThan(try XCTUnwrap(AppVersion("1.9.9")), try XCTUnwrap(AppVersion("1.10.0")))
        XCTAssertLessThan(try XCTUnwrap(AppVersion("1.99.99")), try XCTUnwrap(AppVersion("2.0")))
        XCTAssertLessThan(try XCTUnwrap(AppVersion("1.5")), try XCTUnwrap(AppVersion("1.5.1")))
        XCTAssertFalse(try XCTUnwrap(AppVersion("1.5.0")) < XCTUnwrap(AppVersion("1.5")))
    }

    func testRejectsTextThatIsNotAPlainVersion() {
        for text in ["", "v", "latest", "1.6.0-beta", "1..2", "1.2.3.4.5", "1.-2", "v 1.2", "1.٣"] {
            XCTAssertNil(AppVersion(text), text)
        }
    }

    func testOnlyPackagedAppsHaveAVersion() {
        // XCTest runs outside an `.app` bundle, like `swift run`.
        XCTAssertNil(AppVersion.packagedApp())
    }
}

final class AppReleaseTests: XCTestCase {
    func testReadsGitHubReplyAndPicksThisProcessorsDiskImage() throws {
        let reply = try JSONDecoder().decode(GitHubRelease.self, from: Data(Self.latestReleaseReply.utf8))

        let release = try XCTUnwrap(AppRelease(gitHubRelease: reply, architecture: "arm64"))
        XCTAssertEqual(release.version, AppVersion("1.6.0"))
        XCTAssertEqual(release.pageURL.absoluteString, "https://github.com/stefanovskyi/disk_inspection/releases/tag/v1.6.0")
        XCTAssertEqual(
            release.downloadURL?.absoluteString,
            "https://github.com/stefanovskyi/disk_inspection/releases/download/v1.6.0/SpaceLens-1.6.0-macos-arm64.dmg"
        )

        let intel = try XCTUnwrap(AppRelease(gitHubRelease: reply, architecture: "x86_64"))
        XCTAssertNil(intel.downloadURL, "Without a matching disk image, Download opens the release page")
    }

    func testSkipsDraftsPreReleasesAndUnreadableTags() {
        let page = URL(string: "https://github.com/stefanovskyi/disk_inspection/releases/tag/v2.0.0")!
        XCTAssertNil(AppRelease(gitHubRelease: release(tag: "v2.0.0", page: page, draft: true)))
        XCTAssertNil(AppRelease(gitHubRelease: release(tag: "v2.0.0", page: page, prerelease: true)))
        XCTAssertNil(AppRelease(gitHubRelease: release(tag: "nightly", page: page)))
        XCTAssertNotNil(AppRelease(gitHubRelease: release(tag: "v2.0.0", page: page)))
    }

    func testOpensOnlyHTTPSLinksOnGitHub() {
        let outside = URL(string: "https://example.com/SpaceLens-2.0.0-macos-arm64.dmg")!
        let plain = URL(string: "http://github.com/stefanovskyi/disk_inspection/releases/tag/v2.0.0")!
        let page = URL(string: "https://github.com/stefanovskyi/disk_inspection/releases/tag/v2.0.0")!

        XCTAssertNil(AppRelease(gitHubRelease: release(tag: "v2.0.0", page: plain)))
        let offered = AppRelease(
            gitHubRelease: release(
                tag: "v2.0.0",
                page: page,
                assets: [.init(name: "SpaceLens-2.0.0-macos-arm64.dmg", browserDownloadURL: outside)]
            ),
            architecture: "arm64"
        )
        XCTAssertNotNil(offered)
        XCTAssertNil(offered?.downloadURL)
    }

    private func release(
        tag: String,
        page: URL,
        draft: Bool? = false,
        prerelease: Bool? = false,
        assets: [GitHubRelease.Asset] = []
    ) -> GitHubRelease {
        GitHubRelease(tagName: tag, htmlURL: page, draft: draft, prerelease: prerelease, assets: assets)
    }

    /// The fields GitHub returns for `releases/latest`, trimmed, with others left in to prove they are ignored.
    static let latestReleaseReply = """
    {
      "url": "https://api.github.com/repos/stefanovskyi/disk_inspection/releases/1",
      "html_url": "https://github.com/stefanovskyi/disk_inspection/releases/tag/v1.6.0",
      "id": 1,
      "tag_name": "v1.6.0",
      "name": "SpaceLens 1.6.0",
      "draft": false,
      "prerelease": false,
      "published_at": "2027-01-12T12:00:00Z",
      "assets": [
        {
          "name": "SpaceLens-1.6.0-macos-arm64.dmg",
          "content_type": "application/x-apple-diskimage",
          "size": 8345787,
          "digest": "sha256:a2ef31cc1f3ba23a510d03015034292e4900e78a2ef4be23fcc8f5e71e738204",
          "browser_download_url": "https://github.com/stefanovskyi/disk_inspection/releases/download/v1.6.0/SpaceLens-1.6.0-macos-arm64.dmg"
        },
        {
          "name": "SpaceLens-1.6.0-macos-arm64.dmg.sha256",
          "content_type": "application/octet-stream",
          "size": 98,
          "browser_download_url": "https://github.com/stefanovskyi/disk_inspection/releases/download/v1.6.0/SpaceLens-1.6.0-macos-arm64.dmg.sha256"
        }
      ],
      "body": "## Highlights"
    }
    """
}

final class UpdateCheckPolicyTests: XCTestCase {
    private let release = AppRelease(
        version: AppVersion("1.6.0")!,
        pageURL: URL(string: "https://github.com/stefanovskyi/disk_inspection/releases/tag/v1.6.0")!,
        downloadURL: nil
    )

    func testAutomaticChecksRunAtMostOnceADay() {
        let lastCheck = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(UpdateCheckPolicy.isAutomaticCheckDue(lastCheck: nil, now: lastCheck))
        XCTAssertFalse(UpdateCheckPolicy.isAutomaticCheckDue(lastCheck: lastCheck, now: lastCheck.addingTimeInterval(23 * 3_600)))
        XCTAssertTrue(UpdateCheckPolicy.isAutomaticCheckDue(lastCheck: lastCheck, now: lastCheck.addingTimeInterval(24 * 3_600)))
        XCTAssertTrue(
            UpdateCheckPolicy.isAutomaticCheckDue(lastCheck: lastCheck, now: lastCheck.addingTimeInterval(-60)),
            "A clock set back must not block checks"
        )
    }

    func testOffersOnlyNewerReleasesAndRespectsSkipsInAutomaticChecks() {
        let installed = AppVersion("1.5.1")!
        XCTAssertTrue(UpdateCheckPolicy.offers(release, to: installed, skippedVersion: nil, isManualCheck: false))
        XCTAssertFalse(UpdateCheckPolicy.offers(release, to: AppVersion("1.6")!, skippedVersion: nil, isManualCheck: true))
        XCTAssertFalse(UpdateCheckPolicy.offers(release, to: AppVersion("1.7.0")!, skippedVersion: nil, isManualCheck: true))

        let skipped = AppVersion("1.6.0")
        XCTAssertFalse(UpdateCheckPolicy.offers(release, to: installed, skippedVersion: skipped, isManualCheck: false))
        XCTAssertTrue(UpdateCheckPolicy.offers(release, to: installed, skippedVersion: skipped, isManualCheck: true))
        XCTAssertTrue(
            UpdateCheckPolicy.offers(release, to: installed, skippedVersion: AppVersion("1.5.9"), isManualCheck: false),
            "A release newer than the skipped one is offered"
        )
    }

    func testFullDiskAccessReminderFollowsSigning() {
        let banner = UpdateBanner.available(release, currentVersion: AppVersion("1.5.1")!)
        XCTAssertEqual(banner.title, "SpaceLens 1.6.0 is available")
        XCTAssertEqual(
            banner.message(remindsAboutFullDiskAccess: true),
            "You have 1.5.1. After installing, add SpaceLens to Full Disk Access again."
        )
        XCTAssertEqual(banner.message(remindsAboutFullDiskAccess: false), "You have 1.5.1.")
    }
}

@MainActor
final class AppUpdateStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var domain: String!
    private var opened: [URL] = []
    private var now = Date(timeIntervalSince1970: 2_000_000)

    override func setUp() async throws {
        domain = "local.spacelens.tests.updates.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: domain)
        opened = []
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: domain)
    }

    func testDevelopmentBuildsNeverCheck() async {
        let fetcher = FakeReleaseFetcher(.success(Self.gitHubRelease("v9.0.0")))
        let store = makeStore(fetcher: fetcher, currentVersion: nil)

        store.applicationBecameActive()
        store.checkNow()
        await store.checkTask?.value

        XCTAssertFalse(store.canCheck)
        XCTAssertNil(store.banner)
        XCTAssertEqual(fetcher.callCount, 0)
    }

    func testAsksOnceBeforeAnyAutomaticCheck() async {
        let fetcher = FakeReleaseFetcher(.success(Self.gitHubRelease("v1.6.0")))
        let store = makeStore(fetcher: fetcher)

        store.applicationBecameActive()
        XCTAssertEqual(store.banner, .askAboutAutomaticChecks)
        XCTAssertEqual(fetcher.callCount, 0, "Nothing is sent before the user answers")

        store.allowAutomaticChecks()
        await store.checkTask?.value
        XCTAssertEqual(defaults.string(forKey: AppUpdateStore.automaticChecksKey), "on")
        XCTAssertEqual(fetcher.callCount, 1)
        guard case let .available(release, installed) = store.banner else {
            return XCTFail("Expected an update notice, got \(String(describing: store.banner))")
        }
        XCTAssertEqual(release.version, AppVersion("1.6.0"))
        XCTAssertEqual(installed, AppVersion("1.5.1"))

        let relaunched = makeStore(fetcher: fetcher)
        XCTAssertEqual(relaunched.automaticChecks, .on, "The answer is remembered")
    }

    func testDecliningStopsAutomaticChecksButNotMenuChecks() async {
        let fetcher = FakeReleaseFetcher(.success(Self.gitHubRelease("v1.5.1")))
        let store = makeStore(fetcher: fetcher)

        store.applicationBecameActive()
        store.declineAutomaticChecks()
        store.applicationBecameActive()
        await store.checkTask?.value
        XCTAssertNil(store.banner)
        XCTAssertEqual(fetcher.callCount, 0)
        XCTAssertEqual(defaults.string(forKey: AppUpdateStore.automaticChecksKey), "off")

        store.checkNow()
        await store.checkTask?.value
        XCTAssertEqual(fetcher.callCount, 1)
        XCTAssertEqual(store.banner, .upToDate(AppVersion("1.5.1")!))
    }

    func testAutomaticChecksWaitADayAndFailQuietly() async {
        defaults.set(AutomaticUpdateChecks.on.rawValue, forKey: AppUpdateStore.automaticChecksKey)
        let fetcher = FakeReleaseFetcher(.failure(.unreachable))
        let store = makeStore(fetcher: fetcher)

        store.applicationBecameActive()
        await store.checkTask?.value
        XCTAssertEqual(fetcher.callCount, 1)
        XCTAssertNil(store.banner, "A failed automatic check stays silent")

        now = now.addingTimeInterval(3_600)
        store.applicationBecameActive()
        XCTAssertNil(store.checkTask)
        XCTAssertEqual(fetcher.callCount, 1, "The failed attempt counts as today's check")

        now = now.addingTimeInterval(24 * 3_600)
        fetcher.result = .success(Self.gitHubRelease("v1.5.1"))
        store.applicationBecameActive()
        await store.checkTask?.value
        XCTAssertEqual(fetcher.callCount, 2)
        XCTAssertNil(store.banner, "An automatic check that finds nothing new stays silent")
    }

    func testMenuChecksReportFailuresAndUpToDateNoticesHideThemselves() async throws {
        let fetcher = FakeReleaseFetcher(.failure(.rateLimited))
        let store = makeStore(fetcher: fetcher)

        store.checkNow()
        await store.checkTask?.value
        XCTAssertEqual(store.banner, .checkFailed(.rateLimited))

        fetcher.result = .success(Self.gitHubRelease("v1.5.0"))
        store.checkNow()
        await store.checkTask?.value
        XCTAssertEqual(store.banner, .upToDate(AppVersion("1.5.1")!))

        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(store.banner)
    }

    func testSkippedVersionsReturnOnlyFromTheMenu() async {
        defaults.set(AutomaticUpdateChecks.on.rawValue, forKey: AppUpdateStore.automaticChecksKey)
        let fetcher = FakeReleaseFetcher(.success(Self.gitHubRelease("v1.6.0")))
        let store = makeStore(fetcher: fetcher)

        store.applicationBecameActive()
        await store.checkTask?.value
        store.skipOfferedVersion()
        XCTAssertNil(store.banner)
        XCTAssertEqual(defaults.string(forKey: AppUpdateStore.skippedVersionKey), "1.6.0")

        now = now.addingTimeInterval(25 * 3_600)
        store.applicationBecameActive()
        await store.checkTask?.value
        XCTAssertEqual(fetcher.callCount, 2)
        XCTAssertNil(store.banner, "The skipped version is not offered again automatically")

        store.checkNow()
        await store.checkTask?.value
        if case .available = store.banner {} else {
            XCTFail("A menu check offers a skipped version")
        }
    }

    func testDownloadAndReleaseNotesOpenGitHubLinks() async throws {
        let fetcher = FakeReleaseFetcher(.success(Self.gitHubRelease("v1.6.0")))
        let store = makeStore(fetcher: fetcher)

        store.checkNow()
        await store.checkTask?.value
        store.openReleaseNotes()
        XCTAssertEqual(opened.map(\.lastPathComponent), ["v1.6.0"])
        XCTAssertNotNil(store.banner, "What's New keeps the notice so Download stays available")

        store.download()
        XCTAssertEqual(opened.last?.lastPathComponent, "SpaceLens-1.6.0-macos-arm64.dmg")
        XCTAssertNil(store.banner)
    }

    private func makeStore(
        fetcher: FakeReleaseFetcher,
        currentVersion: AppVersion? = AppVersion("1.5.1")
    ) -> AppUpdateStore {
        AppUpdateStore(
            fetcher: fetcher,
            defaults: defaults,
            currentVersion: currentVersion,
            architecture: "arm64",
            remindsAboutFullDiskAccess: true,
            now: { [unowned self] in self.now },
            openURL: { [unowned self] in self.opened.append($0) },
            upToDateDisplayDuration: .milliseconds(20)
        )
    }

    private static func gitHubRelease(_ tag: String) -> GitHubRelease {
        let version = String(tag.dropFirst())
        let base = "https://github.com/stefanovskyi/disk_inspection/releases"
        return GitHubRelease(
            tagName: tag,
            htmlURL: URL(string: "\(base)/tag/\(tag)")!,
            draft: false,
            prerelease: false,
            assets: [
                .init(
                    name: "SpaceLens-\(version)-macos-arm64.dmg",
                    browserDownloadURL: URL(string: "\(base)/download/\(tag)/SpaceLens-\(version)-macos-arm64.dmg")!
                )
            ]
        )
    }
}

private final class FakeReleaseFetcher: ReleaseFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var storedResult: Result<GitHubRelease, UpdateCheckFailure>
    private var calls = 0

    init(_ result: Result<GitHubRelease, UpdateCheckFailure>) {
        storedResult = result
    }

    var result: Result<GitHubRelease, UpdateCheckFailure> {
        get { lock.withLock { storedResult } }
        set { lock.withLock { storedResult = newValue } }
    }

    var callCount: Int { lock.withLock { calls } }

    func latestRelease() async throws -> GitHubRelease {
        let result = lock.withLock {
            calls += 1
            return storedResult
        }
        return try result.get()
    }
}
