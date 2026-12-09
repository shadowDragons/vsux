import AppKit
import SwiftUI

struct FileTreeInteraction: NSViewRepresentable {
    var onClick: ((NSEvent) -> Void)? = nil
    var onDrop: ([URL]) -> Void
    var onPaste: (([URL]) -> Void)? = nil
    var rootURL: URL? = nil
    var onDrag: (() -> [URL])? = nil
    var validateDrop: (([URL], NSDragOperation) -> Bool)? = nil
    var onInternalDrop: (([URL], NSDragOperation) -> Void)? = nil
    var onHover: (() -> Void)? = nil

    func makeNSView(context: Context) -> InteractionView { InteractionView() }

    func updateNSView(_ view: InteractionView, context: Context) {
        view.onClick = onClick
        view.onDrop = onDrop
        view.onPaste = onPaste
        view.rootURL = rootURL
        view.onDrag = onDrag
        view.validateDrop = validateDrop
        view.onInternalDrop = onInternalDrop
        view.onHover = onHover
    }

    final class InteractionView: NSView, NSUserInterfaceValidations, NSDraggingSource {
        static let internalDragType = NSPasteboard.PasteboardType("com.vsux.file-tree-item")
        var onClick: ((NSEvent) -> Void)?
        var onDrop: (([URL]) -> Void)?
        var onPaste: (([URL]) -> Void)?
        var rootURL: URL?
        var onDrag: (() -> [URL])?
        var validateDrop: (([URL], NSDragOperation) -> Bool)?
        var onInternalDrop: (([URL], NSDragOperation) -> Void)?
        var onHover: (() -> Void)?
        private var mouseDownEvent: NSEvent?
        private var didDrag = false
        private var hoverTask: Task<Void, Never>?
        private static let readingOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            registerForDraggedTypes([.fileURL, Self.internalDragType])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        static func fileURLs(in pasteboard: NSPasteboard) -> [URL] {
            pasteboard.readObjects(forClasses: [NSURL.self], options: readingOptions) as? [URL] ?? []
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard onClick != nil else { return nil }
            // Pass context clicks through to the SwiftUI menus.
            if let event = NSApp.currentEvent {
                switch event.type {
                case .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
                    return nil
                case .leftMouseDown where event.modifierFlags.contains(.control):
                    return nil
                default: break
                }
            }
            return super.hitTest(point)
        }

        override var acceptsFirstResponder: Bool { onPaste != nil }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            mouseDownEvent = event
            didDrag = false
        }
        override func mouseDragged(with event: NSEvent) {
            guard !didDrag, let start = mouseDownEvent, let onDrag,
                  hypot(event.locationInWindow.x - start.locationInWindow.x,
                        event.locationInWindow.y - start.locationInWindow.y) >= 4 else { return }
            let urls = onDrag()
            guard !urls.isEmpty else { return }
            didDrag = true
            let point = convert(event.locationInWindow, from: nil)
            let items = urls.map { url in
                let writer = NSPasteboardItem()
                writer.setString(url.absoluteString, forType: .fileURL)
                writer.setString("1", forType: Self.internalDragType)
                let item = NSDraggingItem(pasteboardWriter: writer)
                item.setDraggingFrame(NSRect(x: point.x, y: point.y, width: 24, height: 24),
                                      contents: NSWorkspace.shared.icon(forFile: url.path))
                return item
            }
            beginDraggingSession(with: items, event: event, source: self)
        }
        override func mouseUp(with event: NSEvent) {
            defer { mouseDownEvent = nil; didDrag = false }
            guard !didDrag else { return }
            if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?(event) }
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? [.copy, .move] : .copy
        }

        @objc func paste(_ sender: Any?) {
            pasteFiles(from: .general)
        }

        func pasteFiles(from pasteboard: NSPasteboard) {
            let urls = Self.fileURLs(in: pasteboard)
            if !urls.isEmpty { onPaste?(urls) }
        }

        func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
            item.action == #selector(paste(_:)) && Self.canReadFiles(in: .general)
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            updateDropFeedback(sender)
        }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { updateDropFeedback(sender) }
        override func draggingExited(_ sender: NSDraggingInfo?) { clearDropFeedback() }
        override func draggingEnded(_ sender: NSDraggingInfo) { clearDropFeedback() }

        private func isInternalDrag(_ sender: NSDraggingInfo) -> Bool {
            guard let source = sender.draggingSource as? InteractionView, let rootURL else { return false }
            return source.rootURL == rootURL && sender.draggingPasteboard.types?.contains(Self.internalDragType) == true
        }

        private func operation(for sender: NSDraggingInfo) -> NSDragOperation {
            let mask = sender.draggingSourceOperationMask
            if isInternalDrag(sender) {
                let prefersCopy = NSEvent.modifierFlags.contains(.option) || mask == .copy
                let operation: NSDragOperation = prefersCopy ? .copy : .move
                guard mask.contains(operation),
                      onInternalDrop != nil,
                      validateDrop?(Self.fileURLs(in: sender.draggingPasteboard), operation) == true else { return [] }
                return operation
            }
            guard onDrop != nil, mask.contains(.copy), Self.canReadFiles(in: sender.draggingPasteboard) else { return [] }
            return .copy
        }

        private func updateDropFeedback(_ sender: NSDraggingInfo) -> NSDragOperation {
            let operation = operation(for: sender)
            if operation.isEmpty {
                clearDropFeedback()
            } else {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
                if hoverTask == nil, let onHover {
                    hoverTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(600))
                        guard !Task.isCancelled else { return }
                        onHover()
                    }
                }
            }
            return operation
        }

        private func clearDropFeedback() {
            layer?.backgroundColor = nil
            hoverTask?.cancel()
            hoverTask = nil
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            clearDropFeedback()
            let operation = operation(for: sender)
            guard !operation.isEmpty else { return false }
            let urls = Self.fileURLs(in: sender.draggingPasteboard)
            guard !urls.isEmpty else { return false }
            if isInternalDrag(sender) { onInternalDrop?(urls, operation) }
            else { onDrop?(urls) }
            return true
        }

        private static func canReadFiles(in pasteboard: NSPasteboard) -> Bool {
            pasteboard.canReadObject(forClasses: [NSURL.self], options: readingOptions)
        }
    }
}
