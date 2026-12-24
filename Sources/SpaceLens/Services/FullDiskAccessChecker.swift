import Darwin
import Foundation

enum FullDiskAccessStatus: Equatable, Sendable {
    case granted
    case needsUserApproval
}

struct FullDiskAccessChecker: Sendable {
    typealias AccessProbe = @Sendable () -> Bool

    enum ProbeResult: Equatable, Sendable {
        case opened
        case denied
        /// The location is missing or failed for a reason unrelated to privacy.
        case inconclusive
    }

    private let accessProbe: AccessProbe

    init(accessProbe: AccessProbe? = nil) {
        self.accessProbe = accessProbe ?? {
            Self.isAccessGranted(
                probing: Self.protectedLocations(
                    homeDirectory: FileManager.default.homeDirectoryForCurrentUser
                )
            )
        }
    }

    /// Re-runs the protected-file probe immediately before a scan or analysis begins.
    func status() -> FullDiskAccessStatus {
        accessProbe() ? .granted : .needsUserApproval
    }

    /// Locations macOS opens only for apps with Full Disk Access.
    ///
    /// No single one exists on every Mac: macOS 27 moved the user's privacy
    /// database, and the others depend on which apps have been used. The
    /// system-wide `/Library/Application Support/com.apple.TCC/TCC.db` is left
    /// out because it can be readable without authorization.
    static func protectedLocations(homeDirectory: URL) -> [URL] {
        let library = homeDirectory.appendingPathComponent("Library", isDirectory: true)
        return [
            library.appendingPathComponent("Application Support/com.apple.TCC/TCC.db", isDirectory: false),
            URL(fileURLWithPath: "/Library/Preferences/com.apple.TimeMachine.plist", isDirectory: false),
            library.appendingPathComponent("Safari", isDirectory: true),
            library.appendingPathComponent("Messages", isDirectory: true),
            library.appendingPathComponent("Mail", isDirectory: true)
        ]
    }

    /// Only an actual refusal counts as missing access. If no location can be
    /// checked, asking for permission could never succeed, so work may proceed
    /// and the scan reports anything it cannot read.
    static func isAccessGranted(
        probing locations: [URL],
        probe: (URL) -> ProbeResult = Self.probe
    ) -> Bool {
        !locations.contains { probe($0) == .denied }
    }

    /// Opens the location read-only and closes it at once, without reading it.
    static func probe(_ url: URL) -> ProbeResult {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if descriptor >= 0 {
            close(descriptor)
            return .opened
        }
        // macOS privacy refusals are EPERM; ordinary file permissions are EACCES.
        return errno == EPERM ? .denied : .inconclusive
    }
}
