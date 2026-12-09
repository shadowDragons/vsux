import AppKit
import Combine
import Foundation

struct FileTreeItem: Identifiable, Equatable {
    var id: String { url.path }
    let url: URL
    let isDirectory: Bool
    let isSymbolicLink: Bool
    var name: String { url.lastPathComponent }
}

struct FileTreeRow: Identifiable {
    var id: String { item.id }
    let item: FileTreeItem
    let depth: Int
}

enum LocalFileError: LocalizedError {
    case invalidName, outsideRoot, symbolicLink, tooLarge, binary, unsaved, changedOnDisk, recursiveCopy
    case mediaTooLarge
    var errorDescription: String? {
        switch self {
        case .invalidName: return L("名称不能为空，且不能包含 /、换行或使用 .、..。")
        case .outsideRoot: return L("此操作仅允许在当前工作区目录内进行。")
        case .symbolicLink: return L("为避免修改链接目标，请在 Finder 中打开此符号链接。")
        case .tooLarge: return L("文件超过 4 MB，请使用外部编辑器打开。")
        case .mediaTooLarge: return L("预览文件超过 64 MB。")
        case .binary: return L("此文件不是 UTF-8 文本，无法在代码编辑器中打开。")
        case .unsaved: return L("文件有未保存的更改，请先保存或关闭该文件。")
        case .changedOnDisk: return L("文件已被其他程序修改。请重新载入，或明确选择覆盖磁盘文件。")
        case .recursiveCopy: return L("无法将文件夹复制到自身或其子文件夹中。")
        }
    }
}

enum FileMediaKind: Equatable {
    case image, svg, pdf

    init?(url: URL) {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpe", "jpeg", "png", "bmp", "gif", "ico", "webp", "avif": self = .image
        case "svg": self = .svg
        case "pdf": self = .pdf
        default: return nil
        }
    }

    var icon: String { self == .pdf ? "doc.richtext" : "photo" }
}

struct MediaFileStamp: Equatable {
    let inode: NSNumber?
    let device: NSNumber?
    let size: NSNumber?
    let modified: Date?

    init(_ attributes: [FileAttributeKey: Any]) {
        inode = attributes[.systemFileNumber] as? NSNumber
        device = attributes[.systemNumber] as? NSNumber
        size = attributes[.size] as? NSNumber
        modified = attributes[.modificationDate] as? Date
    }
}

@MainActor
final class LocalFileDocument: ObservableObject, Identifiable {
    let id = UUID()
    @Published var url: URL { didSet { if url != oldValue { onSessionChange?() } } }
    @Published var text: String
    @Published var savedText: String
    @Published var isPreview: Bool { didSet { if isPreview != oldValue { onSessionChange?() } } }
    @Published var externalChange = false
    @Published var wordWrap = true
    @Published var markdownPreview = false { didSet { if markdownPreview != oldValue { onSessionChange?() } } }
    @Published var markdownPreviewOnly = false { didSet { if markdownPreviewOnly != oldValue { onSessionChange?() } } }
    @Published var markdownSyncScroll = true
    @Published var markdownShowOutline = true
    @Published var markdownAnchor: String?
    @Published var searchSelection: EditorSelectionRequest?
    @Published var findRequest: UUID?
    let findSession = EditorFindSession()
    // Transient view state: survives content/tab switches, never written to the session file.
    var editorPosition: (selection: NSRange, origin: NSPoint)?
    var handledSearchSelectionID: UUID?
    var markdownReadingLine: Double = 1
    var diskData: Data
    @Published fileprivate(set) var mediaKind: FileMediaKind?
    @Published fileprivate(set) var showsSVGSource = false
    @Published fileprivate(set) var mediaRevision = 0
    @Published fileprivate(set) var mediaError: String?
    fileprivate var mediaStamp: MediaFileStamp?
    lazy var imagePreview = ImagePreviewController()
    lazy var pdfPreview = PDFPreviewController()
    var onSessionChange: (() -> Void)?
    var isEditable: Bool { mediaKind == nil || showsSVGSource }
    var canFind: Bool { isEditable || mediaKind == .pdf }
    var isDirty: Bool { isEditable && text != savedText }
    var language: CodeLanguage { CodeLanguage.forFile(url, firstLine: String(text.prefix(512).prefix(while: { !$0.isNewline }))) }

    init(url: URL, text: String, data: Data, isPreview: Bool, mediaKind: FileMediaKind? = nil) {
        self.url = url; self.text = text; savedText = text; diskData = data; self.isPreview = isPreview
        self.mediaKind = mediaKind
    }
}

/// A local, workspace-scoped file service. Opening never launches executable file contents.
@MainActor
final class FileWorkspaceModel: ObservableObject {
    let rootURL: URL
    @Published var children: [String: [FileTreeItem]] = [:]
    @Published var expandedPaths: Set<String> = []
    @Published private(set) var selectedPaths: Set<String> = []
    private var selectionAnchor: String?
    var selectedPath: String? { selectionAnchor.flatMap { selectedPaths.contains($0) ? $0 : nil } }
    @Published var documents: [LocalFileDocument] = [] { didSet { onSessionChange?() } }
    @Published var selectedDocumentID: UUID? {
        didSet {
            selectPath(selectedDocument?.url.path)
            if selectedDocumentID != oldValue { onSessionChange?() }
        }
    }
    @Published var showHidden = true { didSet { refresh() } }
    @Published var filter = "" {
        didSet { if filter != oldValue { selectPath(nil) } }
    }
    @Published var error: String?
    private var documentObservers: [UUID: AnyCancellable] = [:]
    private var refreshTimer: Timer?
    let fileManager: FileManager
    var onSessionChange: (() -> Void)?

    init(rootURL: URL, fileManager: FileManager = .default) {
        self.rootURL = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        self.fileManager = fileManager
        expandedPaths = [self.rootURL.path]
        loadChildren(self.rootURL)
    }
    lazy var search = WorkspaceSearchModel(files: self)
    deinit { refreshTimer?.invalidate() }
    var selectedDocument: LocalFileDocument? { documents.first { $0.id == selectedDocumentID } }
    var rows: [FileTreeRow] {
        func flatten(_ directory: URL, depth: Int) -> [FileTreeRow] {
            (children[directory.path] ?? []).flatMap { item -> [FileTreeRow] in
                let row = FileTreeRow(item: item, depth: depth)
                let descendants = item.isDirectory && expandedPaths.contains(item.id) ? flatten(item.url, depth: depth + 1) : []
                guard !filter.isEmpty else { return [row] + descendants }
                let matches = relativePath(item.url).localizedCaseInsensitiveContains(filter)
                if item.isDirectory { return matches || !descendants.isEmpty ? [row] + descendants : [] }
                return matches ? [row] : []
            }
        }
        return flatten(rootURL, depth: 0)
    }
    func startWatching() {
        guard refreshTimer == nil else { return }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
    }
    func stopWatching() { refreshTimer?.invalidate(); refreshTimer = nil }
    func selectPath(_ path: String?, extending: Bool = false, toggling: Bool = false, visiblePaths: [String] = []) {
        guard let path else { selectionAnchor = nil; selectedPaths = []; return }
        if extending, let selectionAnchor, let start = visiblePaths.firstIndex(of: selectionAnchor),
           let end = visiblePaths.firstIndex(of: path) {
            let range = visiblePaths[min(start, end)...max(start, end)]
            selectedPaths = toggling ? selectedPaths.union(range) : Set(range)
            return
        }
        selectionAnchor = path
        if toggling && !extending {
            if selectedPaths.remove(path) == nil { selectedPaths.insert(path) }
        } else {
            selectedPaths = [path]
        }
    }
    func toggle(_ item: FileTreeItem) {
        guard item.isDirectory, !item.isSymbolicLink else { return }
        if expandedPaths.remove(item.id) == nil { expandedPaths.insert(item.id); loadChildren(item.url) }
    }
    func collapseAll() { expandedPaths = [rootURL.path] }
    func refresh() {
        for path in expandedPaths { loadChildren(URL(fileURLWithPath: path)) }
        for document in documents { checkExternalChange(document) }
    }
    func loadChildren(_ directory: URL) {
        do {
            let urls = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: showHidden ? [] : [.skipsHiddenFiles])
            let items = try urls.map { url -> FileTreeItem in
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return FileTreeItem(url: url.standardizedFileURL, isDirectory: values.isDirectory == true, isSymbolicLink: values.isSymbolicLink == true)
            }.sorted { left, right in
                if left.isDirectory != right.isDirectory { return left.isDirectory }
                return left.name.localizedStandardCompare(right.name) == .orderedAscending
            }
            if children[directory.path] != items { children[directory.path] = items }
        } catch { self.error = L("无法读取目录：\(error.localizedDescription)") }
    }
    func open(_ url: URL, preview: Bool = true, skipUnsupported: Bool = false) {
        do {
            let url = try checked(url)
            if let current = documents.first(where: { $0.url == url }) {
                if !preview { current.isPreview = false }
                selectedDocumentID = current.id; return
            }
            let kind = FileMediaKind(url: url)
            let attributes = try regularFileAttributes(at: url)
            let data = try readFile(at: url, attributes: attributes, asMedia: kind != nil)
            let text = try kind == nil ? sourceText(data) : ""
            let document = LocalFileDocument(url: url, text: text, data: data, isPreview: preview, mediaKind: kind)
            if kind != nil { document.mediaStamp = MediaFileStamp(attributes) }
            document.onSessionChange = { [weak self] in self?.onSessionChange?() }
            if let previous = documents.first(where: { $0.isPreview && !$0.isDirty }) {
                documentObservers[previous.id] = nil; documents.removeAll { $0.id == previous.id }
            }
            documents.append(document); selectedDocumentID = document.id
            documentObservers[document.id] = document.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        } catch LocalFileError.tooLarge where skipUnsupported {
        } catch LocalFileError.mediaTooLarge where skipUnsupported {
        } catch LocalFileError.binary where skipUnsupported {
        } catch { self.error = L("打开失败：\(error.localizedDescription)") }
    }
    func update(_ document: LocalFileDocument, text: String) {
        guard document.isEditable else { return }
        document.text = text
        if document.isDirty { document.isPreview = false }
    }
    func saveSelected() { guard let document = selectedDocument else { return }; save(document) }
    @discardableResult
    func save(_ document: LocalFileDocument, overwrite: Bool = false) -> Bool {
        guard document.isEditable else { return false }
        do {
            let url = try checked(document.url)
            _ = try regularFileAttributes(at: url)
            let disk = try Data(contentsOf: url)
            guard overwrite || disk == document.diskData else { document.externalChange = true; throw LocalFileError.changedOnDisk }
            let data = Data(document.text.utf8)
            try data.write(to: document.url, options: .atomic)
            document.savedText = document.text; document.diskData = data; document.externalChange = false; document.isPreview = false
            if document.mediaKind != nil {
                document.mediaStamp = try? MediaFileStamp(regularFileAttributes(at: url))
                document.mediaRevision += 1
            }
            reconcileFileKind(document)
            return true
        } catch { self.error = L("保存失败：\(error.localizedDescription)"); return false }
    }
    func reload(_ document: LocalFileDocument) {
        do {
            if document.mediaKind != nil && !document.showsSVGSource {
                try refreshMedia(document, force: true)
                return
            }
            let url = try checked(document.url)
            let attributes = try regularFileAttributes(at: url)
            let data = try readFile(at: url, attributes: attributes, asMedia: document.mediaKind != nil)
            let text = try sourceText(data)
            document.text = text; document.savedText = text; document.diskData = data; document.externalChange = false
            if document.mediaKind != nil {
                document.mediaStamp = MediaFileStamp(attributes)
                document.mediaRevision += 1
            }
            reconcileFileKind(document)
        } catch { self.error = L("重新载入失败：\(error.localizedDescription)") }
    }
    func checkExternalChange(_ document: LocalFileDocument) {
        if document.mediaKind != nil && !document.showsSVGSource {
            do { try refreshMedia(document) }
            catch {
                document.mediaStamp = nil
                let message = error.localizedDescription
                if document.mediaError != message { document.mediaError = message }
            }
            return
        }
        guard let url = try? checked(document.url), (try? regularFileAttributes(at: url)) != nil,
              let data = try? Data(contentsOf: url),
              data != document.diskData else { return }
        if !document.isDirty { reload(document) } else { document.externalChange = true }
    }
    @discardableResult
    func setSVGSource(_ document: LocalFileDocument, show: Bool) -> Bool {
        guard document.mediaKind == .svg else { return false }
        guard document.showsSVGSource != show else { return true }
        do {
            if show {
                try refreshMedia(document)
                document.text = try sourceText(document.diskData)
                document.savedText = document.text
            } else {
                guard !document.isDirty else { throw LocalFileError.unsaved }
                try refreshMedia(document)
            }
            document.showsSVGSource = show
            document.externalChange = false
            document.onSessionChange?()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    private func refreshMedia(_ document: LocalFileDocument, force: Bool = false) throws {
        let url = try checked(document.url)
        let attributes = try regularFileAttributes(at: url)
        let stamp = MediaFileStamp(attributes)
        guard force || stamp != document.mediaStamp else { return }
        let data = try readFile(at: url, attributes: attributes, asMedia: true)
        document.mediaStamp = stamp
        if data != document.diskData {
            document.diskData = data
            document.mediaRevision += 1
        }
        document.mediaError = nil
    }

    private func regularFileAttributes(at url: URL) throws -> [FileAttributeKey: Any] {
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        let type = attributes[.type] as? FileAttributeType
        guard type != .typeSymbolicLink else { throw LocalFileError.symbolicLink }
        guard type == .typeRegular else { throw LocalFileError.binary }
        return attributes
    }

    private func readFile(at url: URL, attributes: [FileAttributeKey: Any], asMedia: Bool) throws -> Data {
        let limit = (asMedia ? 64 : 4) * 1024 * 1024
        let tooLarge: LocalFileError = asMedia ? .mediaTooLarge : .tooLarge
        guard ((attributes[.size] as? NSNumber)?.uint64Value ?? 0) <= UInt64(limit) else { throw tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw tooLarge }
        return data
    }

    private func sourceText(_ data: Data) throws -> String {
        guard data.count <= 4 * 1024 * 1024 else { throw LocalFileError.tooLarge }
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { throw LocalFileError.binary }
        return text
    }
    func close(_ document: LocalFileDocument, discard: Bool = false) -> Bool {
        guard discard || !document.isDirty else { return false }
        let index = documents.firstIndex { $0.id == document.id } ?? 0
        documents.removeAll { $0.id == document.id }; documentObservers[document.id] = nil
        if selectedDocumentID == document.id { selectedDocumentID = documents.isEmpty ? nil : documents[min(index, documents.count - 1)].id }
        return true
    }
    func closeWithPrompt(_ document: LocalFileDocument) {
        if document.isDirty {
            let alert = NSAlert(); alert.messageText = L("保存对“\(document.url.lastPathComponent)”的更改？"); alert.informativeText = L("关闭前未保存的更改将丢失。")
            alert.addButton(withTitle: L("保存")); alert.addButton(withTitle: L("不保存")); alert.addButton(withTitle: L("取消"))
            switch alert.runModal() {
            case .alertFirstButtonReturn: guard save(document) else { return }
            case .alertSecondButtonReturn: break
            default: return
            }
        }
        _ = close(document, discard: true)
    }
    @discardableResult
    func create(name: String, directory: Bool, in parent: URL? = nil) throws -> URL {
        let name = try checkedName(name)
        let parent = try checked(parent ?? rootURL)
        let url = parent.appendingPathComponent(name, isDirectory: directory)
        if directory { try fileManager.createDirectory(at: url, withIntermediateDirectories: false) }
        else { try Data().write(to: url, options: .withoutOverwriting) }
        expandedPaths.insert(parent.path); loadChildren(parent)
        if !directory { open(url, preview: false) }
        return url
    }
    func rename(_ item: FileTreeItem, to name: String) throws {
        let source = try checked(item.url)
        let destination = source.deletingLastPathComponent().appendingPathComponent(try checkedName(name), isDirectory: item.isDirectory)
        if source == destination { return }
        try fileManager.moveItem(at: source, to: destination)
        remapMovedItem(from: source, to: destination)
        refresh()
    }

    private func remapMovedItem(from source: URL, to destination: URL) {
        for document in documents where document.url.path == source.path || document.url.path.hasPrefix(source.path + "/") {
            let suffix = String(document.url.path.dropFirst(source.path.count))
            document.url = URL(fileURLWithPath: destination.path + suffix)
            if !document.isDirty { reconcileFileKind(document) }
        }
        expandedPaths = Set(expandedPaths.map { $0 == source.path || $0.hasPrefix(source.path + "/") ? destination.path + $0.dropFirst(source.path.count) : $0 })
        children = children.filter { $0.key != source.path && !$0.key.hasPrefix(source.path + "/") }
        selectionAnchor = selectionAnchor.map { isAtOrBelow($0, source.path) ? destination.path + $0.dropFirst(source.path.count) : $0 }
        selectedPaths = Set(selectedPaths.map { isAtOrBelow($0, source.path) ? destination.path + $0.dropFirst(source.path.count) : $0 })
    }

    private func reconcileFileKind(_ document: LocalFileDocument) {
        let kind = FileMediaKind(url: document.url)
        guard kind != document.mediaKind else { return }
        guard let text = try? (kind == nil ? sourceText(document.diskData) : "") else {
            _ = close(document)
            return
        }
        document.text = text
        document.savedText = text
        document.mediaKind = kind
        document.showsSVGSource = false
        document.mediaStamp = nil
        document.mediaError = nil
        document.mediaRevision += 1
        if kind != nil { checkExternalChange(document) }
        document.onSessionChange?()
    }

    func dragSources(for item: FileTreeItem) -> [URL] {
        if !selectedPaths.contains(item.id) { selectPath(item.id) }
        return selectedPaths.sorted().map { URL(fileURLWithPath: $0) }
    }

    func checkedDragSources(_ sources: [URL], into directory: URL, copy: Bool) throws -> [URL] {
        let parent = try checked(directory)
        let attributes = try fileManager.attributesOfItem(atPath: parent.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw LocalFileError.invalidName }
        let urls = try sources.map { source -> URL in
            let url = try checked(source)
            guard url.path != rootURL.path else { throw LocalFileError.outsideRoot }
            guard !isAtOrBelow(parent.path, url.path) else { throw LocalFileError.recursiveCopy }
            let attributes = try fileManager.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType != .typeSymbolicLink else { throw LocalFileError.symbolicLink }
            if attributes[.type] as? FileAttributeType == .typeDirectory {
                var relationship: FileManager.URLRelationship = .other
                try fileManager.getRelationship(&relationship, ofDirectoryAt: url, toItemAt: parent)
                guard relationship == .other else { throw LocalFileError.recursiveCopy }
            }
            return url
        }
        let paths = Set(urls.map(\.path))
        var seen: Set<String> = []
        let targets = urls.filter { url in
            seen.insert(url.path).inserted && !paths.contains { $0 != url.path && isAtOrBelow(url.path, $0) }
        }
        guard copy || !targets.contains(where: { $0.deletingLastPathComponent().path == parent.path }) else {
            throw LocalFileError.invalidName
        }
        return targets
    }

    func canDropFiles(_ sources: [URL], into directory: URL, copy: Bool) -> Bool {
        guard let targets = try? checkedDragSources(sources, into: directory, copy: copy) else { return false }
        return !targets.isEmpty
    }

    @discardableResult
    func moveFiles(_ sources: [URL], into directory: URL,
                   confirmReplacement: (URL) -> Bool = { _ in false }) throws -> [URL] {
        let parent = try checked(directory)
        let targets = try checkedDragSources(sources, into: parent, copy: false)
        var moved: [URL] = []
        defer {
            if !moved.isEmpty {
                var ancestor = parent
                while ancestor.path != rootURL.path {
                    expandedPaths.insert(ancestor.path)
                    ancestor.deleteLastPathComponent()
                }
                selectedPaths = Set(moved.map(\.path))
                selectionAnchor = moved.first?.path
                refresh()
            }
        }
        for source in targets {
            let destination = parent.appendingPathComponent(source.lastPathComponent)
            if let existing = try? fileManager.attributesOfItem(atPath: destination.path) {
                _ = try checked(destination)
                guard existing[.type] as? FileAttributeType != .typeSymbolicLink else { throw LocalFileError.symbolicLink }
                if existing[.type] as? FileAttributeType == .typeDirectory {
                    var relationship: FileManager.URLRelationship = .other
                    try fileManager.getRelationship(&relationship, ofDirectoryAt: destination, toItemAt: source)
                    guard relationship == .other else { throw LocalFileError.recursiveCopy }
                }
                let original = try fileManager.attributesOfItem(atPath: source.path)
                guard confirmReplacement(destination) else { continue }
                _ = try checkedDragSources([source], into: parent, copy: false)
                _ = try checked(destination)
                for (url, attributes) in [(source, original), (destination, existing)] {
                    let current = try fileManager.attributesOfItem(atPath: url.path)
                    guard current[.systemNumber] as? NSNumber == attributes[.systemNumber] as? NSNumber,
                          current[.systemFileNumber] as? NSNumber == attributes[.systemFileNumber] as? NSNumber,
                          current[.modificationDate] as? Date == attributes[.modificationDate] as? Date else {
                        throw LocalFileError.changedOnDisk
                    }
                }
                let affected = documents.filter { isAtOrBelow($0.url.path, destination.path) }
                guard !affected.contains(where: \.isDirty) else { throw LocalFileError.unsaved }
                // Keep both complete items until the swap and backup have committed.
                let staging = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                  appropriateFor: parent, create: true)
                defer { try? fileManager.removeItem(at: staging) }
                guard renamex_np(source.path, destination.path, UInt32(RENAME_SWAP)) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                if renamex_np(source.path, staging.appendingPathComponent("replaced").path, UInt32(RENAME_EXCL)) != 0 {
                    let code = POSIXErrorCode(rawValue: errno) ?? .EIO
                    _ = renamex_np(source.path, destination.path, UInt32(RENAME_SWAP))
                    throw POSIXError(code)
                }
                for document in affected { _ = close(document) }
                expandedPaths = expandedPaths.filter { !isAtOrBelow($0, destination.path) }
                children = children.filter { !isAtOrBelow($0.key, destination.path) }
            } else {
                guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
            remapMovedItem(from: source, to: destination)
            moved.append(destination)
        }
        return moved
    }
    enum ImportMethod { case drop, paste }

    func importDirectory(for item: FileTreeItem?) -> URL {
        guard let item else { return rootURL }
        return item.isDirectory && !item.isSymbolicLink ? item.url : item.url.deletingLastPathComponent()
    }

    var selectedImportDirectory: URL {
        guard let selectedPath else { return rootURL }
        let url = URL(fileURLWithPath: selectedPath)
        let item = children[url.deletingLastPathComponent().path]?.first { $0.id == selectedPath }
        // A filtered result can be in a directory that the tree has never loaded.
        return item.map(importDirectory(for:)) ?? url.deletingLastPathComponent()
    }

    func importFiles(_ sources: [URL], into directory: URL, method: ImportMethod,
                     confirmReplacement: (URL) -> Bool = { _ in false }) async -> [URL] {
        var imported: [URL] = []
        var failure: String?
        var seen: Set<String> = []
        for source in sources where source.isFileURL {
            let source = source.standardizedFileURL
            guard seen.insert(source.path).inserted else { continue }
            do {
                let parent = try checked(directory)
                if let destination = try await importItem(source, into: parent, method: method, confirmReplacement: confirmReplacement) {
                    imported.append(destination)
                }
            } catch {
                failure = failure ?? L("无法导入“\(source.lastPathComponent)”：\(error.localizedDescription)")
            }
        }
        if let first = imported.first {
            var parent = first.deletingLastPathComponent()
            while parent.path != rootURL.path {
                expandedPaths.insert(parent.path)
                parent.deleteLastPathComponent()
            }
            refresh()
            selectPath(first.path)
        }
        if let failure { error = failure }
        return imported
    }

    private func importItem(_ source: URL, into parent: URL, method: ImportMethod,
                            confirmReplacement: (URL) -> Bool) async throws -> URL? {
        let manager = fileManager
        let name = source.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else { throw LocalFileError.invalidName }
        let sourceAttributes = try manager.attributesOfItem(atPath: source.path)
        let type = sourceAttributes[.type] as? FileAttributeType
        let isDirectory = type == .typeDirectory
        var parent = parent
        if isDirectory {
            var relationship: FileManager.URLRelationship = .other
            try manager.getRelationship(&relationship, ofDirectoryAt: source, toItemAt: parent)
            if relationship == .same, method == .paste, parent.path != rootURL.path {
                parent = try checked(parent.deletingLastPathComponent())
            } else if relationship != .other {
                throw LocalFileError.recursiveCopy
            }
        }

        let originalDestination = parent.appendingPathComponent(name)
        let existing = try? manager.attributesOfItem(atPath: originalDestination.path)
        if method == .drop, let existing {
            if existing[.systemNumber] as? NSNumber == sourceAttributes[.systemNumber] as? NSNumber,
               existing[.systemFileNumber] as? NSNumber == sourceAttributes[.systemFileNumber] as? NSNumber { return nil }
            _ = try checked(originalDestination)
            if existing[.type] as? FileAttributeType == .typeDirectory {
                var relationship: FileManager.URLRelationship = .other
                try manager.getRelationship(&relationship, ofDirectoryAt: originalDestination, toItemAt: source)
                guard relationship == .other else { throw LocalFileError.recursiveCopy }
            }
            guard confirmReplacement(originalDestination) else { return nil }
        }

        // Stage on the destination volume so a failed copy cannot leave a partial file or folder in the tree.
        let copyParent = parent
        let staging = try await Task.detached(priority: .userInitiated) {
            let directory = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                            appropriateFor: copyParent, create: true)
            do {
                try manager.copyItem(at: source, to: directory.appendingPathComponent(name))
                return directory
            } catch {
                try? manager.removeItem(at: directory)
                throw error
            }
        }.value
        defer { try? manager.removeItem(at: staging) }
        _ = try checked(parent)
        let stagedItem = staging.appendingPathComponent(name)

        if method == .drop, let existing {
            let destination = try checked(originalDestination)
            let current = try manager.attributesOfItem(atPath: destination.path)
            guard current[.systemFileNumber] as? NSNumber == existing[.systemFileNumber] as? NSNumber,
                  current[.modificationDate] as? Date == existing[.modificationDate] as? Date else {
                throw LocalFileError.changedOnDisk
            }
            let affected = documents.filter { isAtOrBelow($0.url.path, destination.path) }
            guard !affected.contains(where: \.isDirty) else { throw LocalFileError.unsaved }
            // Swap keeps the existing item present until the replacement is ready.
            guard renamex_np(stagedItem.path, destination.path, UInt32(RENAME_SWAP)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            if isDirectory || existing[.type] as? FileAttributeType == .typeDirectory || type == .typeSymbolicLink {
                for document in affected { _ = close(document) }
                expandedPaths = expandedPaths.filter { ($0 == destination.path && isDirectory) || !isAtOrBelow($0, destination.path) }
                children = children.filter { !isAtOrBelow($0.key, destination.path) }
            }
            return destination
        }

        var destination = originalDestination
        while renamex_np(stagedItem.path, destination.path, UInt32(RENAME_EXCL)) != 0 {
            let code = POSIXErrorCode(rawValue: errno) ?? .EIO
            guard method == .paste, code == .EEXIST else { throw POSIXError(code) }
            destination = parent.appendingPathComponent(nextCopyName(destination.lastPathComponent, isDirectory: isDirectory))
        }
        return destination
    }

    private func nextCopyName(_ name: String, isDirectory: Bool) -> String {
        let suffix = isDirectory ? "" : (name as NSString).pathExtension
        let stem = suffix.isEmpty ? name : (name as NSString).deletingPathExtension
        let copy: String
        if let range = stem.range(of: #" copy [0-9]+$"#, options: .regularExpression),
           let number = Int(stem[range].dropFirst(6)), number < Int.max {
            copy = "\(stem[..<range.lowerBound]) copy \(number + 1)"
        } else {
            copy = stem.hasSuffix(" copy") ? stem + " 2" : stem + " copy"
        }
        return suffix.isEmpty ? copy : copy + "." + suffix
    }
    func trash(_ item: FileTreeItem) throws {
        try trash([item])
    }
    func trash(_ items: [FileTreeItem]) throws {
        let urls = try items.map { item in
            let url = try checked(item.url, permitSymlink: true)
            guard url.path != rootURL.path else { throw LocalFileError.outsideRoot }
            // Allow trashing a symlink itself. Its parent must still be inside the workspace.
            _ = try checked(url.deletingLastPathComponent())
            return url
        }
        let paths = Set(urls.map(\.path))
        var seen: Set<String> = []
        let targets = urls.filter { url in
            guard seen.insert(url.path).inserted else { return false }
            var parent = url.deletingLastPathComponent()
            while parent.path != rootURL.path {
                if paths.contains(parent.path) { return false }
                parent.deleteLastPathComponent()
            }
            return true
        }
        let operations = try targets.map { url in
            _ = try fileManager.attributesOfItem(atPath: url.path)
            let affected = documents.filter { isAtOrBelow($0.url.path, url.path) }
            guard !affected.contains(where: \.isDirty) else { throw LocalFileError.unsaved }
            return (url, affected)
        }

        // If one move fails, refresh the tree for any moves that already succeeded.
        defer { refresh() }
        for (url, affected) in operations {
            try fileManager.trashItem(at: url, resultingItemURL: nil)
            let remainingSelection = selectedPaths.filter { !isAtOrBelow($0, url.path) }
            let remainingAnchor = selectionAnchor.flatMap { isAtOrBelow($0, url.path) ? nil : $0 }
            for document in affected { _ = close(document) }
            selectionAnchor = remainingAnchor
            selectedPaths = remainingSelection
            expandedPaths = expandedPaths.filter { !isAtOrBelow($0, url.path) }
            children = children.filter { !isAtOrBelow($0.key, url.path) }
        }
    }
    private func isAtOrBelow(_ path: String, _ directory: String) -> Bool {
        path == directory || path.hasPrefix(directory.hasSuffix("/") ? directory : directory + "/")
    }
    func relativePath(_ url: URL) -> String {
        let path = url.path
        return path.hasPrefix(rootURL.path + "/") ? String(path.dropFirst(rootURL.path.count + 1)) : url.lastPathComponent
    }
    private func checkedName(_ value: String) throws -> String {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\n"), !name.contains("\r"), !name.contains("\0") else { throw LocalFileError.invalidName }
        return name
    }
    private func checked(_ url: URL, permitSymlink: Bool = false) throws -> URL {
        let normalized = url.standardizedFileURL
        guard isAtOrBelow(normalized.path, rootURL.path) else { throw LocalFileError.outsideRoot }
        if !permitSymlink {
            let resolved = normalized.resolvingSymlinksInPath()
            guard resolved == normalized else { throw LocalFileError.symbolicLink }
        }
        return normalized
    }
}
