import Foundation

struct PreviousScanStore: Sendable {
    private struct Archive: Codable {
        let version: Int
        var summaries: [String: PreviousScanSummary]
    }

    private static let archiveVersion = 1
    private static let retainedSummaryLimit = 24
    private static let accessLock = NSLock()

    let fileURL: URL

    init(fileURL: URL = Self.defaultFileURL) {
        self.fileURL = fileURL
    }

    func load() -> [String: PreviousScanSummary] {
        Self.withExclusiveAccess { loadWithoutLocking() }
    }

    /// Keeps reads and writes of the archive apart across every store value.
    static func withExclusiveAccess<T>(_ body: () throws -> T) rethrows -> T {
        accessLock.lock()
        defer { accessLock.unlock() }
        return try body()
    }

    private func loadWithoutLocking() -> [String: PreviousScanSummary] {
        guard let data = try? Data(contentsOf: fileURL),
              let archive = try? JSONDecoder().decode(Archive.self, from: data),
              archive.version == Self.archiveVersion else { return [:] }
        return archive.summaries
    }

    /// Adds saved summaries to those already in memory. Summaries in memory come from
    /// scans finished in this session, so they win over a file read that ends later.
    static func merging(
        saved: [String: PreviousScanSummary],
        into current: [String: PreviousScanSummary]
    ) -> [String: PreviousScanSummary] {
        current.merging(saved) { current, _ in current }
    }

    func store(_ summary: PreviousScanSummary) throws {
        try Self.withExclusiveAccess { try storeWithoutLocking(summary) }
    }

    private func storeWithoutLocking(_ summary: PreviousScanSummary) throws {
        var summaries = loadWithoutLocking()
        summaries[summary.volumeIdentifier] = summary
        if summaries.count > Self.retainedSummaryLimit {
            let retainedIDs = Set(
                summaries.values
                    .sorted { $0.scannedAt > $1.scannedAt }
                    .prefix(Self.retainedSummaryLimit)
                    .map(\.volumeIdentifier)
            )
            summaries = summaries.filter { retainedIDs.contains($0.key) }
        }

        let archive = Archive(version: Self.archiveVersion, summaries: summaries)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(archive)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: .atomic)
    }

    /// The folder holding SpaceLens' own support files.
    static var defaultDirectoryURL: URL {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return applicationSupport.appendingPathComponent("SpaceLens", isDirectory: true)
    }

    private static var defaultFileURL: URL {
        defaultDirectoryURL.appendingPathComponent("PreviousScans.json", isDirectory: false)
    }
}
