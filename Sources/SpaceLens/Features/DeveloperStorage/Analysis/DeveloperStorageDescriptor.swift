import Foundation

struct DeveloperStorageRequest: Sendable {
    let homeDirectory: URL
    let environment: [String: String]
    let automaticProjectContainers: [URL]
    let projectContainers: [URL]
    let systemJDKDirectories: [URL]
    let homebrewPrefixes: [URL]

    init(
        homeDirectory: URL,
        environment: [String: String],
        automaticProjectContainers: [URL] = [],
        projectContainers: [URL],
        systemJDKDirectories: [URL] = [],
        homebrewPrefixes: [URL] = []
    ) {
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.environment = environment
        self.automaticProjectContainers = automaticProjectContainers.map(\.standardizedFileURL)
        self.projectContainers = projectContainers.map(\.standardizedFileURL)
        self.systemJDKDirectories = systemJDKDirectories.map(\.standardizedFileURL)
        self.homebrewPrefixes = homebrewPrefixes.map(\.standardizedFileURL)
    }

    static func currentUser(projectContainers: [URL] = []) -> Self {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        return Self(
            homeDirectory: home,
            environment: ProcessInfo.processInfo.environment,
            automaticProjectContainers: [home],
            projectContainers: projectContainers,
            systemJDKDirectories: [
                home.appendingPathComponent("Library/Java/JavaVirtualMachines", isDirectory: true),
                URL(fileURLWithPath: "/Library/Java/JavaVirtualMachines", isDirectory: true)
            ],
            homebrewPrefixes: [
                URL(fileURLWithPath: "/opt/homebrew", isDirectory: true),
                URL(fileURLWithPath: "/usr/local", isDirectory: true)
            ]
        )
    }
}

struct DeveloperArtifactRule: Equatable, Sendable {
    let components: [String]
    let kind: DeveloperArtifactKind

    init(_ relativePath: String, kind: DeveloperArtifactKind) {
        components = relativePath.split(separator: "/").map(String.init)
        self.kind = kind
    }

    func matches(_ candidate: [Substring]) -> Bool {
        candidate.starts(with: components) { $0 == $1 }
    }
}

struct DeveloperArtifactDescriptor: Equatable, Sendable {
    let ecosystemID: DeveloperEcosystemID
    let scope: DeveloperStorageScope
    let evidence: DeveloperStorageEvidence
    let kind: DeveloperArtifactKind
    let name: String
    let url: URL
    let projectURL: URL?
    let rules: [DeveloperArtifactRule]
    let symlinkBoundaryURL: URL?

    init(
        ecosystemID: DeveloperEcosystemID,
        scope: DeveloperStorageScope,
        evidence: DeveloperStorageEvidence? = nil,
        kind: DeveloperArtifactKind,
        name: String,
        url: URL,
        projectURL: URL? = nil,
        rules: [DeveloperArtifactRule] = [],
        symlinkBoundaryURL: URL? = nil
    ) {
        self.ecosystemID = ecosystemID
        self.scope = scope
        if let evidence {
            self.evidence = evidence
        } else {
            self.evidence = switch scope {
            case .project: .projectMarker
            case .toolManaged: .toolManagedPath
            case .shared: .knownSharedPath
            case .unattributed: .artifactOnly
            }
        }
        self.kind = kind
        self.name = name
        self.url = url.standardizedFileURL
        self.projectURL = projectURL?.standardizedFileURL
        self.rules = rules
        self.symlinkBoundaryURL = symlinkBoundaryURL?.standardizedFileURL
    }

    var id: String {
        "\(ecosystemID.rawValue)|\(scope.rawValue)|\(url.standardizedFileURL.path)"
    }
}

/// Assigns items below a descriptor's root to artifact kinds. The rule with the
/// most components wins, and the earlier rule wins a tie. Prepared once per
/// location, because it runs for every scanned item.
struct DeveloperArtifactMatcher: Sendable {
    private let defaultKind: DeveloperArtifactKind
    private let rootPathLength: Int
    private let rulesByPrecedence: [DeveloperArtifactRule]

    init(_ descriptor: DeveloperArtifactDescriptor) {
        defaultKind = descriptor.kind
        rootPathLength = descriptor.url.path.utf8.count
        rulesByPrecedence = descriptor.rules.enumerated()
            .sorted {
                if $0.element.components.count == $1.element.components.count {
                    return $0.offset < $1.offset
                }
                return $0.element.components.count > $1.element.components.count
            }
            .map(\.element)
    }

    /// `itemURL` must be the descriptor's URL or a plain path below it, as
    /// `ScannedFileItem.url` is.
    func category(for itemURL: URL) -> DeveloperArtifactKind {
        guard let deepestRule = rulesByPrecedence.first else { return defaultKind }
        let relativeComponents = itemURL.path.utf8
            .dropFirst(rootPathLength)
            .split(separator: UInt8(ascii: "/"), maxSplits: deepestRule.components.count)
            .map { Substring($0) }
        return rulesByPrecedence.first { $0.matches(relativeComponents) }?.kind ?? defaultKind
    }
}

protocol DeveloperStorageAnalyzing: Sendable {
    func analyze(
        request: DeveloperStorageRequest,
        onProgress: @escaping @Sendable (DeveloperStorageProgress) -> Void
    ) async throws -> DeveloperStorageReport
}
