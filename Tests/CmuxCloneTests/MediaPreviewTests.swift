import AppKit
import PDFKit
import SwiftUI
import XCTest
@testable import CmuxClone

final class MediaPreviewTests: XCTestCase {
    @MainActor func testImagePreviewOpensAboveTextLimitAndReloadsWithoutLosingZoom() throws {
        _ = NSApplication.shared
        let root = try temporaryWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("image.PNG")
        var original = try png(width: 120, height: 80, color: .systemBlue)
        original.append(Data(repeating: 0, count: 4 * 1024 * 1024))
        try original.write(to: url)
        let files = FileWorkspaceModel(rootURL: root)
        files.open(url)
        let document = try XCTUnwrap(files.selectedDocument)
        XCTAssertEqual(document.mediaKind, .image)
        XCTAssertFalse(document.isEditable)
        XCTAssertTrue(document.isPreview)
        files.update(document, text: "unrelated")
        XCTAssertFalse(files.save(document, overwrite: true))
        XCTAssertEqual(try Data(contentsOf: url), original)
        let window = showEditor(files)
        defer { window.orderOut(nil) }
        settle(window)
        let controller = document.imagePreview
        XCTAssertTrue(controller.scrollView.window === window)
        XCTAssertEqual(controller.dimensions?.width, 120)
        XCTAssertEqual(controller.dimensions?.height, 80)
        XCTAssertEqual(controller.scrollView.imageView.frame.width, 120, accuracy: 1)
        controller.setZoom(5)
        XCTAssertEqual(controller.scrollView.imageView.frame.width, 600, accuracy: 1)
        let next = try png(width: 70, height: 25, color: .systemOrange)
        try next.write(to: url, options: .atomic)
        files.refresh()
        settle(window)
        XCTAssertEqual(controller.dimensions?.width, 70)
        XCTAssertEqual(controller.zoom, 5)

        try Data("invalid image".utf8).write(to: url, options: .atomic)
        files.refresh()
        settle(window)
        XCTAssertNil(controller.dimensions)
        try next.write(to: url, options: .atomic)
        files.refresh()
        settle(window)
        XCTAssertEqual(controller.dimensions?.width, 70)

        try FileManager.default.removeItem(at: url)
        files.refresh()
        XCTAssertNotNil(document.mediaError)
        try next.write(to: url)
        files.refresh()
        settle(window)
        XCTAssertNil(document.mediaError)
        XCTAssertTrue(controller.scrollView.window === window)
    }

    @MainActor func testPDFRendersAndPreservesPageAndTabState() throws {
        _ = NSApplication.shared
        let root = try temporaryWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("document.pdf")
        let otherURL = root.appendingPathComponent("plain.txt")
        try pdf().write(to: url)
        try Data("ordinary text".utf8).write(to: otherURL)
        let files = FileWorkspaceModel(rootURL: root)
        files.open(url, preview: false)
        let document = try XCTUnwrap(files.selectedDocument)
        let window = showEditor(files)
        defer { window.orderOut(nil) }
        settle(window)
        let controller = document.pdfPreview
        XCTAssertTrue(controller.pdfView.window === window)
        XCTAssertEqual(controller.pageCount, 2)
        XCTAssertEqual(controller.page, 1)
        XCTAssertGreaterThan(controller.zoomPercent, 0)
        controller.setZoom(.fixed(1.25))
        XCTAssertEqual(controller.zoomPercent, 125)
        controller.goToPage("2")
        settle(window)
        XCTAssertEqual(controller.page, 2)
        XCTAssertEqual(controller.outline.map(\.title), ["Second section"])
        controller.goToPage(1)
        controller.goToSection(try XCTUnwrap(controller.outline.first))
        XCTAssertEqual(controller.page, 2)

        controller.find("sample", direction: 1)
        XCTAssertEqual(controller.matchCount, 2)
        XCTAssertEqual(controller.page, 1)
        controller.find("sample", direction: 1)
        XCTAssertEqual(controller.page, 2)
        XCTAssertEqual(controller.matchIndex, 2)
        controller.find("sample", direction: -1)
        XCTAssertEqual(controller.page, 1)
        controller.goToPage(2)

        files.open(otherURL)
        settle(window)
        XCTAssertNil(controller.pdfView.window)
        files.open(url)
        settle(window)
        XCTAssertTrue(controller.pdfView.window === window)
        XCTAssertEqual(controller.page, 2)
        XCTAssertEqual(controller.zoomPercent, 125)
        try pdf(lastText: "replacement page").write(to: url, options: .atomic)
        files.refresh()
        settle(window)
        XCTAssertEqual(controller.page, 2)
        XCTAssertTrue(controller.pdfView.currentPage?.string?.contains("replacement page") == true)

        let restored = FileWorkspaceModel(rootURL: root)
        restored.restoreSession(files.sessionSnapshot)
        XCTAssertEqual(restored.selectedDocument?.mediaKind, .pdf)
        XCTAssertEqual(restored.documents.count, 2)
    }

    @MainActor func testSVGCanSwitchToSearchableSourceAndPreservesUnsavedWork() async throws {
        _ = NSApplication.shared
        let root = try temporaryWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("graphic.svg")
        let source = #"<svg xmlns="http://www.w3.org/2000/svg" width="72" height="40"><rect width="72" height="40" fill="yellow"/></svg>"#
        try Data(source.utf8).write(to: url)
        let files = FileWorkspaceModel(rootURL: root)
        files.open(url)
        let document = try XCTUnwrap(files.selectedDocument)
        XCTAssertEqual(document.mediaKind, .svg)
        document.imagePreview.load(document.diskData, kind: .svg, revision: document.mediaRevision)
        XCTAssertEqual(document.imagePreview.dimensions?.width, 72)
        let results = try WorkspaceSearchEngine.search(root: root, query: .init(text: "yellow"))
        let result = try XCTUnwrap(results.files.first)
        XCTAssertTrue(files.search.open(result, match: try XCTUnwrap(result.matches.first)))
        XCTAssertEqual(files.selectedDocument?.id, document.id)
        XCTAssertEqual(document.text, source)
        XCTAssertTrue(document.isPreview)
        let edited = source.replacingOccurrences(of: "yellow", with: "blue")
        files.update(document, text: edited)
        XCTAssertFalse(files.setSVGSource(document, show: false))
        XCTAssertTrue(document.isDirty)
        XCTAssertTrue(files.save(document))

        let restored = FileWorkspaceModel(rootURL: root)
        restored.restoreSession(files.sessionSnapshot)
        XCTAssertEqual(restored.selectedDocument?.showsSVGSource, true)
        XCTAssertEqual(restored.selectedDocument?.text, edited)

        XCTAssertTrue(files.setSVGSource(document, show: false))
        XCTAssertFalse(document.isEditable)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), edited)
    }

    @MainActor func testLockedPDFAndInvalidPDFRecover() throws {
        _ = NSApplication.shared
        let controller = PDFPreviewController()
        let document = try XCTUnwrap(PDFDocument(data: pdf()))
        let encrypted = try XCTUnwrap(document.dataRepresentation(options: [
            PDFDocumentWriteOption.userPasswordOption: "test-password",
            PDFDocumentWriteOption.ownerPasswordOption: "fixture-owner"
        ]))
        controller.load(encrypted, revision: 0)
        XCTAssertTrue(controller.locked)
        controller.unlock("wrong")
        XCTAssertTrue(controller.wrongPassword)
        controller.unlock("test-password")
        XCTAssertFalse(controller.locked)
        XCTAssertEqual(controller.pageCount, 2)
        controller.load(Data("invalid pdf".utf8), revision: 1)
        XCTAssertEqual(controller.pageCount, 0)
        controller.load(try pdf(), revision: 2)
        XCTAssertEqual(controller.pageCount, 2)
    }

    @MainActor func testRenamingAcrossPreviewKindsPreservesDirtyTextUntilItIsSaved() throws {
        let root = try temporaryWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("vector.txt")
        try Data("draft".utf8).write(to: url)
        let files = FileWorkspaceModel(rootURL: root)
        files.open(url, preview: false)
        let document = try XCTUnwrap(files.selectedDocument)
        let source = #"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40"/>"#
        files.update(document, text: source)
        try files.rename(.init(url: url, isDirectory: false, isSymbolicLink: false), to: "vector.svg")
        XCTAssertTrue(document.isDirty)
        XCTAssertTrue(document.isEditable)
        XCTAssertTrue(files.save(document))
        XCTAssertEqual(document.mediaKind, .svg)
        XCTAssertFalse(document.isEditable)
        XCTAssertEqual(try String(contentsOf: document.url, encoding: .utf8), source)
        try files.rename(.init(url: document.url, isDirectory: false, isSymbolicLink: false), to: "vector.txt")
        XCTAssertTrue(document.isEditable)
        XCTAssertEqual(document.text, source)
    }

    private func temporaryWorkspace() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    @MainActor private func showEditor(_ files: FileWorkspaceModel) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 460), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: FileEditorArea(model: files))
        window.makeKeyAndOrderFront(nil)
        return window
    }

    @MainActor private func settle(_ window: NSWindow) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    @MainActor private func png(width: Int, height: Int, color: NSColor) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        color.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    @MainActor private func pdf(lastText: String = "Second sample") throws -> Data {
        let buffer = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: buffer as CFMutableData))
        var bounds = CGRect(x: 0, y: 0, width: 320, height: 440)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        for text in ["First sample", lastText] {
            context.beginPDFPage(nil)
            context.textPosition = CGPoint(x: 25, y: 380)
            let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 16)])
            CTLineDraw(CTLineCreateWithAttributedString(string), context)
            context.endPDFPage()
        }
        context.closePDF()
        let document = try XCTUnwrap(PDFDocument(data: buffer as Data))
        let root = PDFOutline()
        let entry = PDFOutline()
        entry.label = "Second section"
        entry.destination = PDFDestination(page: try XCTUnwrap(document.page(at: 1)), at: NSPoint(x: 0, y: 438))
        root.insertChild(entry, at: 0)
        document.outlineRoot = root
        return try XCTUnwrap(document.dataRepresentation())
    }
}
