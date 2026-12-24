import Foundation
import XCTest
@testable import SpaceLens

final class FullDiskAccessCheckerTests: XCTestCase {
    func testProtectedLocationsAvoidWorldReadableSystemDatabase() {
        let homeDirectory = URL(fileURLWithPath: "/Users/example", isDirectory: true)
        let paths = FullDiskAccessChecker.protectedLocations(homeDirectory: homeDirectory).map(\.path)

        XCTAssertTrue(paths.contains("/Users/example/Library/Application Support/com.apple.TCC/TCC.db"))
        XCTAssertGreaterThan(paths.count, 1)
        XCTAssertFalse(paths.contains("/Library/Application Support/com.apple.TCC/TCC.db"))
    }

    /// macOS 27 no longer keeps the user's privacy database in the home folder.
    func testMissingDatabaseDoesNotHideGrantedAccess() {
        let locations = Self.locations(["moved", "readable"])

        XCTAssertTrue(FullDiskAccessChecker.isAccessGranted(probing: locations) {
            $0.lastPathComponent == "moved" ? .inconclusive : .opened
        })
    }

    func testAnyRefusedLocationNeedsApproval() {
        let locations = Self.locations(["moved", "readable", "refused"])

        XCTAssertFalse(FullDiskAccessChecker.isAccessGranted(probing: locations) {
            switch $0.lastPathComponent {
            case "moved": .inconclusive
            case "refused": .denied
            default: .opened
            }
        })
    }

    func testNoCheckableLocationDoesNotBlockWork() {
        XCTAssertTrue(FullDiskAccessChecker.isAccessGranted(
            probing: Self.locations(["one", "two"])
        ) { _ in .inconclusive })
    }

    func testProbeDistinguishesReadableAndMissingLocations() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("file")
        try Data("x".utf8).write(to: file)

        XCTAssertEqual(FullDiskAccessChecker.probe(directory), .opened)
        XCTAssertEqual(FullDiskAccessChecker.probe(file), .opened)
        XCTAssertEqual(
            FullDiskAccessChecker.probe(directory.appendingPathComponent("missing")),
            .inconclusive
        )
    }

    func testStatusRerunsProbeBeforeEveryActivity() {
        let probe = SequencedAccessProbe([false, true, false])
        let checker = FullDiskAccessChecker(accessProbe: { probe.next() })

        XCTAssertEqual(checker.status(), .needsUserApproval)
        XCTAssertEqual(checker.status(), .granted)
        XCTAssertEqual(checker.status(), .needsUserApproval)
    }

    func testGrantedProbeAllowsActivity() {
        let checker = FullDiskAccessChecker(accessProbe: { true })

        XCTAssertEqual(checker.status(), .granted)
    }

    private static func locations(_ names: [String]) -> [URL] {
        names.map { URL(fileURLWithPath: "/example/\($0)") }
    }
}

private final class SequencedAccessProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [Bool]

    init(_ results: [Bool]) {
        self.results = results
    }

    func next() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return results.isEmpty ? false : results.removeFirst()
    }
}
