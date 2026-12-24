import Foundation

struct AICodingRootDescriptor: Equatable, Sendable {
    let toolID: AICodingToolID
    let name: String
    let url: URL
    let explanation: String
    let defaultCategory: AICodingStorageCategory
    let rules: [AICodingPathRule]
    let nodeDisplayNames: [String: String]
    let symlinkBoundaryURL: URL?
    let reportsWhenMissing: Bool

    init(
        toolID: AICodingToolID,
        name: String,
        url: URL,
        explanation: String,
        defaultCategory: AICodingStorageCategory,
        rules: [AICodingPathRule],
        nodeDisplayNames: [String: String] = [:],
        symlinkBoundaryURL: URL? = nil,
        reportsWhenMissing: Bool = true
    ) {
        self.toolID = toolID
        self.name = name
        self.url = url
        self.explanation = explanation
        self.defaultCategory = defaultCategory
        self.rules = rules
        self.nodeDisplayNames = Self.standardizedDisplayNames(nodeDisplayNames)
        self.symlinkBoundaryURL = symlinkBoundaryURL
        self.reportsWhenMissing = reportsWhenMissing
    }

    var id: String { "\(toolID.rawValue)|\(url.standardizedFileURL.path)" }

    func category(for itemURL: URL) -> AICodingStorageCategory {
        AICodingRootMatcher(self).category(for: itemURL.standardizedFileURL.pathComponents)
    }

    func standardized() -> Self {
        Self(
            toolID: toolID,
            name: name,
            url: url.standardizedFileURL,
            explanation: explanation,
            defaultCategory: defaultCategory,
            rules: rules,
            nodeDisplayNames: nodeDisplayNames,
            symlinkBoundaryURL: symlinkBoundaryURL?.standardizedFileURL,
            reportsWhenMissing: reportsWhenMissing
        )
    }

    func absorbing(_ nested: Self) -> Self {
        guard toolID == nested.toolID,
              AICodingToolsAnalyzer.contains(url, nested.url),
              url.standardizedFileURL.path != nested.url.standardizedFileURL.path else {
            return self
        }
        let rootComponents = url.standardizedFileURL.pathComponents
        let nestedComponents = nested.url.standardizedFileURL.pathComponents
        let prefix = Array(nestedComponents.dropFirst(rootComponents.count))
        let nestedRootRule = AICodingPathRule(
            prefix.joined(separator: "/"),
            category: nested.defaultCategory,
            title: nested.name,
            explanation: nested.explanation
        )
        let rebasedRules = nested.rules.map { $0.prefixing(prefix) }
        let additions = [nestedRootRule] + rebasedRules
        let mergedRules = rules + additions.filter { !rules.contains($0) }
        let mergedDisplayNames = nodeDisplayNames.merging(nested.nodeDisplayNames) { current, _ in
            current
        }
        return Self(
            toolID: toolID,
            name: name,
            url: url,
            explanation: explanation,
            defaultCategory: defaultCategory,
            rules: mergedRules,
            nodeDisplayNames: mergedDisplayNames,
            symlinkBoundaryURL: symlinkBoundaryURL,
            reportsWhenMissing: reportsWhenMissing
        )
    }

    private static func standardizedDisplayNames(_ displayNames: [String: String]) -> [String: String] {
        displayNames.reduce(into: [:]) { result, entry in
            let path = URL(fileURLWithPath: entry.key).standardizedFileURL.path
            if result[path] == nil {
                result[path] = entry.value
            }
        }
    }
}

/// A descriptor prepared for matching many items: its root and rule order are resolved once.
struct AICodingRootMatcher: Sendable {
    let id: String
    let root: StandardizedPathRoot
    private let rootComponentCount: Int
    private let rulesByPrecedence: [AICodingPathRule]
    private let defaultCategory: AICodingStorageCategory

    init(_ descriptor: AICodingRootDescriptor) {
        id = descriptor.id
        root = StandardizedPathRoot(descriptor.url)
        rootComponentCount = descriptor.url.standardizedFileURL.pathComponents.count
        rulesByPrecedence = descriptor.rules.enumerated()
            .sorted { left, right in
                if left.element.components.count == right.element.components.count {
                    return left.offset < right.offset
                }
                return left.element.components.count > right.element.components.count
            }
            .map(\.element)
        defaultCategory = descriptor.defaultCategory
    }

    /// `itemComponents` are the path components of a standardized item URL.
    func category(for itemComponents: [String]) -> AICodingStorageCategory {
        guard itemComponents.count >= rootComponentCount else { return defaultCategory }
        let relativeComponents = Array(itemComponents.dropFirst(rootComponentCount))
        return rulesByPrecedence.first { $0.matches(relativeComponents) }?.category ?? defaultCategory
    }
}

/// A directory prepared for repeated containment checks against already standardized paths.
struct StandardizedPathRoot: Sendable {
    let path: String
    /// The path with a trailing slash, so a sibling sharing the name's beginning never matches.
    let prefix: String

    init(_ url: URL) {
        path = url.standardizedFileURL.path
        prefix = path == "/" ? path : path + "/"
    }

    func contains(_ standardizedPath: String) -> Bool {
        standardizedPath == path || standardizedPath.hasPrefix(prefix)
    }
}
