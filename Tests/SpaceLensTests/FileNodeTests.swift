import Foundation
import XCTest
@testable import SpaceLens

final class FileNodeTests: XCTestCase {
    func testEqualityUsesImmutableArenaIdentity() throws {
        let rootURL = URL(fileURLWithPath: "/identity-test", isDirectory: true)
        let root = FileNode(
            url: rootURL,
            name: "identity-test",
            size: 1,
            isDirectory: true,
            isReadable: true,
            children: [
                FileNode(
                    url: rootURL.appendingPathComponent("child"),
                    name: "child",
                    size: 1,
                    isDirectory: false,
                    isReadable: true,
                    children: []
                )
            ]
        )

        XCTAssertEqual(root, root)
        XCTAssertNotEqual(root, try XCTUnwrap(root.children.first))

        let independentlyCreatedRoot = FileNode(
            url: rootURL,
            name: root.name,
            size: root.size,
            isDirectory: root.isDirectory,
            isReadable: root.isReadable,
            children: root.children
        )
        XCTAssertNotEqual(root, independentlyCreatedRoot)
    }

    func testPathsKeepSpecialCharactersAndNeedNoFilesOnDisk() throws {
        let rootPath = "/spacelens-missing-\(UUID().uuidString)/root folder"
        let names = ["with space", "100%", "50%25", "a#b", "what?", "Café", "Cafe\u{301}", "їжак", "\u{212B}\u{2126}", "日本語", "한글", "🗂️", "a:b", "semi;colon", ".hidden"]
        let root = makeRoot(at: rootPath, children: names.map { name in
            snapshot(name, isDirectory: true, children: [snapshot(name, isDirectory: false)])
        })

        XCTAssertEqual(root.id, rootPath)
        XCTAssertEqual(root.children.count, names.count)
        for (name, folder) in zip(names, root.children) {
            let file = try XCTUnwrap(folder.children.first)
            XCTAssertEqual(folder.id, "\(rootPath)/\(name)")
            XCTAssertEqual(file.id, "\(rootPath)/\(name)/\(name)")
            for node in [folder, file] {
                // String equality ignores how accents are encoded, but chart colors do not.
                XCTAssertEqual(Array(node.id.utf8), Array(node.url.path.utf8))
                XCTAssertEqual(node.id, node.url.standardizedFileURL.path)
                // The scanned flag, not the disk, decides the trailing slash.
                XCTAssertEqual(node.url, URL(fileURLWithPath: node.id, isDirectory: node.isDirectory))
                XCTAssertEqual(node.url.hasDirectoryPath, node.isDirectory)
            }
        }
    }

    func testStoredFlagWinsOverTheItemNowOnDisk() throws {
        // `/usr/bin` is a folder on disk, but this scan recorded a file.
        let root = makeRoot(at: "/usr", children: [snapshot("bin", isDirectory: false)])
        let child = try XCTUnwrap(root.children.first)

        XCTAssertEqual(child.id, "/usr/bin")
        XCTAssertFalse(child.url.hasDirectoryPath)
    }

    func testFilesystemRootPathsHaveOneLeadingSlash() throws {
        let root = makeRoot(at: "/", children: [
            snapshot("Users", isDirectory: true, children: [snapshot("Shared", isDirectory: true)]),
            snapshot("Smaller items", isDirectory: false, isAggregate: true)
        ])
        let users = try XCTUnwrap(root.children.first)

        XCTAssertEqual(root.id, "/")
        XCTAssertEqual(users.id, "/Users")
        XCTAssertEqual(users.children.first?.id, "/Users/Shared")
        XCTAssertEqual(root.children.last?.id, "/#spacelens-aggregate")
        XCTAssertEqual(root.children.last?.url.path, "/")
    }

    func testAggregatesResolveToTheirParentFolder() throws {
        let root = makeRoot(at: "/spacelens-missing/root", children: [
            snapshot("folder", isDirectory: true, children: [
                snapshot("Smaller items", isDirectory: false, isAggregate: true)
            ]),
            snapshot("Smaller items", isDirectory: false, isAggregate: true)
        ])
        let folder = try XCTUnwrap(root.children.first)
        let nested = try XCTUnwrap(folder.children.first)
        let direct = try XCTUnwrap(root.children.last)

        XCTAssertEqual(nested.id, "/spacelens-missing/root/folder#spacelens-aggregate")
        XCTAssertEqual(nested.url, folder.url)
        XCTAssertTrue(nested.url.hasDirectoryPath)
        XCTAssertEqual(direct.id, "/spacelens-missing/root#spacelens-aggregate")
        XCTAssertEqual(direct.url, root.url)
    }

    private func makeRoot(at path: String, children: [FileNodeSnapshot]) -> FileNode {
        FileNode(
            rootURL: URL(fileURLWithPath: path, isDirectory: true),
            snapshot: snapshot("root", isDirectory: true, children: children)
        )
    }

    private func snapshot(
        _ name: String,
        isDirectory: Bool,
        isAggregate: Bool = false,
        children: [FileNodeSnapshot] = []
    ) -> FileNodeSnapshot {
        FileNodeSnapshot(
            name: name,
            size: 1,
            isDirectory: isDirectory,
            isReadable: true,
            children: children,
            isAggregate: isAggregate
        )
    }
}
