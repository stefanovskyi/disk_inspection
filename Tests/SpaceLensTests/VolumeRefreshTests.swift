import Foundation
import XCTest
@testable import SpaceLens

/// Covers how the disk list and saved scan summaries arrive after launch.
@MainActor
final class VolumeRefreshTests: XCTestCase {
    private var directory: URL!
    private var store: PreviousScanStore!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SpaceLensVolumeRefresh-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = PreviousScanStore(fileURL: directory.appendingPathComponent("summary.json"))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testSavedScanIsPresentedAndReadOnlyOnce() async throws {
        let volume = try startupVolume()
        try store.store(summary(for: volume, folder: "saved"))
        let model = makeModel()
        try await waitUntil { !model.isDiscoveringVolumes }
        XCTAssertEqual(model.result?.root.children.map(\.name), ["saved"])

        try store.store(summary(for: volume, folder: "written-later"))
        model.refreshVolumes()
        XCTAssertTrue(model.isDiscoveringVolumes)
        try await waitUntil { !model.isDiscoveringVolumes }

        XCTAssertEqual(model.previousScanSummary?.root.children.map(\.name), ["saved"])
    }

    func testDiskListArrivesBeforeSavedScansAndCancelledRefreshesKeepTheLoad() async throws {
        let volume = try startupVolume()
        try store.store(summary(for: volume, folder: "saved"))
        let archive = HeldArchive()
        defer { archive.release() }
        let model = makeModel()

        try await waitUntil { !model.volumes.isEmpty }
        XCTAssertNotNil(model.selectedVolumeOverview)
        XCTAssertNil(model.previousScanSummary)
        XCTAssertTrue(model.isDiscoveringVolumes)

        model.refreshVolumes()
        model.refreshVolumes()
        archive.release()
        try await waitUntil { !model.isDiscoveringVolumes }

        XCTAssertEqual(model.previousScanSummary?.root.children.map(\.name), ["saved"])
        XCTAssertEqual(model.result?.root.children.map(\.name), ["saved"])
        XCTAssertFalse(model.canNavigateBack)
    }

    func testDiskChosenDuringTheLoadOpensItsSavedScanWithoutOfferingARescan() async throws {
        let volume = try startupVolume()
        try store.store(summary(for: volume, folder: "saved"))
        let archive = HeldArchive()
        defer { archive.release() }
        let model = makeModel()
        try await waitUntil { !model.volumes.isEmpty }

        model.selectVolume(try XCTUnwrap(model.volumes.first { $0.id == volume.id }))
        XCTAssertFalse(model.isRequestingRescan)
        archive.release()
        try await waitUntil { !model.isDiscoveringVolumes }

        XCTAssertEqual(model.result?.root.children.map(\.name), ["saved"])
        XCTAssertFalse(model.isRequestingRescan)
    }

    func testDiskChosenDuringTheLoadIsOfferedAScanWhenNoneIsSaved() async throws {
        let volume = try startupVolume()
        let archive = HeldArchive()
        defer { archive.release() }
        let model = makeModel()
        try await waitUntil { !model.volumes.isEmpty }

        model.selectVolume(try XCTUnwrap(model.volumes.first { $0.id == volume.id }))
        archive.release()
        try await waitUntil { !model.isDiscoveringVolumes }

        XCTAssertNil(model.result)
        XCTAssertEqual(model.pendingRescanVolume?.id, volume.id)
    }

    func testScanFinishedDuringTheLoadIsNotReplacedByTheSavedOne() async throws {
        let volume = try startupVolume()
        try store.store(summary(for: volume, folder: "saved"))
        let archive = HeldArchive()
        defer { archive.release() }
        let model = makeModel(scanner: FixedScanner(result: result(at: volume.url, folder: "fresh")))
        try await waitUntil { !model.volumes.isEmpty }

        model.scan(volume.url)
        try await waitUntil { !model.isScanning }
        archive.release()
        try await waitUntil {
            !model.isDiscoveringVolumes
                && model.previousScanSummary?.root.children.map(\.name) == ["fresh"]
        }
        model.refreshVolumes()
        try await waitUntil { !model.isDiscoveringVolumes }

        XCTAssertEqual(model.previousScanSummary?.root.children.map(\.name), ["fresh"])
        XCTAssertEqual(model.result?.root.children.map(\.name), ["fresh"])
    }

    private func startupVolume() throws -> VolumeInfo {
        try XCTUnwrap(VolumeDiscovery().startupVolume())
    }

    private func makeModel(scanner: any VolumeScanning = DiskScanner()) -> AppViewModel {
        AppViewModel(
            scanner: scanner,
            fullDiskAccessChecker: FullDiskAccessChecker(accessProbe: { true }),
            previousScanStore: store
        )
    }

    private func summary(for volume: VolumeInfo, folder: String) -> PreviousScanSummary {
        PreviousScanSummary(result: result(at: volume.url, folder: folder), volume: volume)
    }

    private func result(at url: URL, folder: String) -> ScanResult {
        let child = FileNodeSnapshot(
            name: folder, size: 10, isDirectory: true, isReadable: true, children: []
        )
        let root = FileNode(rootURL: url, snapshot: FileNodeSnapshot(
            name: "Disk", size: 10, isDirectory: true, isReadable: true, children: [child], itemCount: 2
        ))
        return ScanResult(root: root, duration: 1, itemsScanned: 2, unreadableItems: 0)
    }

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Timed out waiting for the volume refresh")
                return
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}

private struct FixedScanner: VolumeScanning {
    let result: ScanResult

    func scan(url: URL, onProgress: @escaping @Sendable (ScanProgress) -> Void) async throws -> ScanResult {
        result
    }
}

/// Holds the archive's lock on its own thread, so reading it blocks until `release`.
private final class HeldArchive: Sendable {
    private let gate = DispatchSemaphore(value: 0)

    init() {
        let held = DispatchSemaphore(value: 0)
        let gate = gate
        Thread.detachNewThread {
            PreviousScanStore.withExclusiveAccess {
                held.signal()
                gate.wait()
            }
        }
        held.wait()
    }

    /// Safe to call again after the lock is released.
    func release() { gate.signal() }
}
