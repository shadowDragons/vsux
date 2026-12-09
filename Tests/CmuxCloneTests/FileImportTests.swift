import AppKit
import XCTest
@testable import CmuxClone

final class FileImportTests: XCTestCase {
    @MainActor func testPastesFilesAndFoldersWithoutReplacingExistingItems() async throws {
        let base = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let source = base.appendingPathComponent("source")
        let root = base.appendingPathComponent("workspace")
        let directory = root.appendingPathComponent("ui 参考")
        let folder = source.appendingPathComponent("design.v2")
        for url in [folder, directory] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        let file = source.appendingPathComponent("外部图片.png")
        let payload = Data([0, 1, 2, 3])
        try payload.write(to: file)
        try payload.write(to: folder.appendingPathComponent("nested.png"))
        try Data("original".utf8).write(to: directory.appendingPathComponent(file.lastPathComponent))
        try FileManager.default.createDirectory(at: directory.appendingPathComponent(folder.lastPathComponent), withIntermediateDirectories: false)

        let model = FileWorkspaceModel(rootURL: root)
        model.selectPath(directory.path)
        XCTAssertEqual(model.selectedImportDirectory.path, directory.path)
        let results = await model.importFiles([file, folder, file], into: model.selectedImportDirectory, method: .paste)
        XCTAssertNil(model.error)
        XCTAssertEqual(results.map(\.lastPathComponent), ["外部图片 copy.png", "design.v2 copy"])
        XCTAssertEqual(try Data(contentsOf: results[0]), payload)
        XCTAssertEqual(try Data(contentsOf: results[1].appendingPathComponent("nested.png")), payload)
        XCTAssertEqual(try Data(contentsOf: file), payload)
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent(file.lastPathComponent), encoding: .utf8), "original")
        XCTAssertEqual(model.selectedPath, results[0].path)
        XCTAssertTrue(model.rows.contains { $0.item.url.path == results[1].path })
        let repeated = await model.importFiles([file], into: directory, method: .paste)
        XCTAssertEqual(repeated.first?.lastPathComponent, "外部图片 copy 2.png")
    }

    @MainActor func testDropConflictCancelReplaceAndUnsavedEdits() async throws {
        let base = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let source = base.appendingPathComponent("file.txt")
        let root = base.appendingPathComponent("workspace")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let target = root.appendingPathComponent(source.lastPathComponent)
        try Data("existing".utf8).write(to: target)
        try Data("external".utf8).write(to: source)
        let model = FileWorkspaceModel(rootURL: root)

        let cancelled = await model.importFiles([source], into: root, method: .drop) { url in
            XCTAssertEqual(url.path, target.path)
            return false
        }
        XCTAssertTrue(cancelled.isEmpty)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "existing")

        model.open(target)
        let document = try XCTUnwrap(model.selectedDocument)
        model.update(document, text: "unsaved")
        let blocked = await model.importFiles([source], into: root, method: .drop) { _ in true }
        XCTAssertTrue(blocked.isEmpty)
        XCTAssertNotNil(model.error)
        XCTAssertEqual(document.text, "unsaved")
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "existing")

        _ = model.close(document, discard: true)
        let replaced = await model.importFiles([source], into: root, method: .drop) { _ in true }
        XCTAssertEqual(replaced.map(\.path), [target.path])
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "external")
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "external")
    }

    @MainActor func testInternalMovePreservesOpenDocumentAndRejectsRecursiveTargets() throws {
        let base = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appendingPathComponent("workspace")
        let folder = root.appendingPathComponent("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("note.txt")
        try Data("before".utf8).write(to: source)
        let model = FileWorkspaceModel(rootURL: root)
        model.open(source, preview: false)
        let document = try XCTUnwrap(model.selectedDocument)
        model.update(document, text: "edited")

        XCTAssertFalse(model.canDropFiles([folder], into: folder, copy: false))
        XCTAssertFalse(model.canDropFiles([root], into: folder, copy: false))
        let moved = try model.moveFiles([source], into: folder)
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        XCTAssertEqual(moved, [destination])
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(document.url, destination)
        XCTAssertTrue(document.isDirty)
        XCTAssertTrue(model.save(document))
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "edited")
        XCTAssertEqual(model.selectedPath, destination.path)
        XCTAssertTrue(model.rows.contains { $0.id == destination.path })
    }

    @MainActor func testRejectsRecursiveAndOutsideWorkspaceCopiesButContinuesBatch() async throws {
        let base = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appendingPathComponent("workspace")
        let child = root.appendingPathComponent("child")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        let file = base.appendingPathComponent("valid.txt")
        try Data().write(to: file)
        let model = FileWorkspaceModel(rootURL: root)

        let outside = await model.importFiles([file], into: base, method: .paste)
        XCTAssertTrue(outside.isEmpty)
        XCTAssertNotNil(model.error)
        model.error = nil
        let results = await model.importFiles([root, file], into: child, method: .drop)
        XCTAssertEqual(results.map(\.path), [child.appendingPathComponent(file.lastPathComponent).path])
        XCTAssertNotNil(model.error)
        XCTAssertFalse(FileManager.default.fileExists(atPath: child.appendingPathComponent(root.lastPathComponent).path))
    }

    private func fixture() throws -> URL {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
        return base
    }
}
