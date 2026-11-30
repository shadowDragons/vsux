import AppKit
import SwiftUI

struct FileTreeInteraction: NSViewRepresentable {
    var onClick: ((NSEvent) -> Void)? = nil
    var onDrop: ([URL]) -> Void
    var onPaste: (([URL]) -> Void)? = nil

    func makeNSView(context: Context) -> InteractionView { InteractionView() }

    func updateNSView(_ view: InteractionView, context: Context) {
        view.onClick = onClick
        view.onDrop = onDrop
        view.onPaste = onPaste
    }

    final class InteractionView: NSView, NSUserInterfaceValidations {
        var onClick: ((NSEvent) -> Void)?
        var onDrop: (([URL]) -> Void)?
        var onPaste: (([URL]) -> Void)?
        private static let readingOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            registerForDraggedTypes([.fileURL])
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
        override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }
        override func mouseUp(with event: NSEvent) {
            if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?(event) }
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
            guard sender.draggingSourceOperationMask.contains(.copy), Self.canReadFiles(in: sender.draggingPasteboard) else { return [] }
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
            return .copy
        }

        override func draggingExited(_ sender: NSDraggingInfo?) { layer?.backgroundColor = nil }
        override func draggingEnded(_ sender: NSDraggingInfo) { layer?.backgroundColor = nil }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            layer?.backgroundColor = nil
            let urls = Self.fileURLs(in: sender.draggingPasteboard)
            guard sender.draggingSourceOperationMask.contains(.copy), !urls.isEmpty, let onDrop else { return false }
            onDrop(urls)
            return true
        }

        private static func canReadFiles(in pasteboard: NSPasteboard) -> Bool {
            pasteboard.canReadObject(forClasses: [NSURL.self], options: readingOptions)
        }
    }
}
