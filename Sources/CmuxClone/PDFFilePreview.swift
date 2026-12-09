import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct PDFFilePreview: View {
    @ObservedObject var document: LocalFileDocument
    @ObservedObject var controller: PDFPreviewController
    @State private var pageInput = ""
    @State private var password = ""
    @State private var showFind = false
    @State private var query = ""
    @FocusState private var findFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let error = document.mediaError {
                MediaPreviewMessage(text: error)
            } else if controller.locked {
                VStack(spacing: 10) {
                    Label(L("此 PDF 受密码保护。"), systemImage: "lock.doc")
                    SecureField(L("密码"), text: $password).textFieldStyle(.roundedBorder)
                        .onSubmit(unlock)
                    Button(L("解锁"), action: unlock)
                    if controller.wrongPassword { Text(L("密码不正确。")).foregroundStyle(.secondary) }
                }.frame(width: 240).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if controller.pageCount > 0 {
                toolbar
                Divider()
                if showFind { findBar; Divider() }
                NativeMediaView(view: controller.pdfView)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MediaPreviewMessage(text: L("无法显示此 PDF。"))
            }
        }
        .onAppear {
            query = controller.findQuery
            load()
        }
        .onChange(of: document.mediaRevision) { _, _ in load() }
        .onChange(of: controller.page) { _, page in pageInput = String(page) }
        .onChange(of: document.findRequest) { _, _ in
            guard controller.pageCount > 0, document.mediaError == nil else { return }
            showFind = true
            findFocused = true
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            IconButton(symbol: "chevron.left", help: L("上一页")) { controller.goToPage(controller.page - 1) }
                .disabled(controller.page <= 1)
            TextField(L("页码"), text: $pageInput)
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.center).frame(width: 48)
                .onSubmit {
                    controller.goToPage(pageInput)
                    pageInput = String(controller.page)
                }
            Text("/ \(controller.pageCount)").monospacedDigit()
            IconButton(symbol: "chevron.right", help: L("下一页")) { controller.goToPage(controller.page + 1) }
                .disabled(controller.page >= controller.pageCount)
            Divider().frame(height: 14)
            IconButton(symbol: "minus.magnifyingglass", help: L("缩小")) { controller.zoom(by: -1) }
            Menu {
                Button(L("适合页宽")) { controller.setZoom(.fitWidth) }
                Button(L("适合整页")) { controller.setZoom(.fitPage) }
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2, 3, 4], id: \.self) { scale in
                    Button("\(Int(scale * 100))%") { controller.setZoom(.fixed(scale)) }
                }
            } label: {
                Text("\(controller.zoomPercent)%")
            }.fixedSize()
            IconButton(symbol: "plus.magnifyingglass", help: L("放大")) { controller.zoom(by: 1) }
            Spacer(minLength: 0)
            if !controller.outline.isEmpty {
                Menu {
                    ForEach(controller.outline) { entry in
                        Button(String(repeating: "  ", count: entry.depth) + entry.title) { controller.goToSection(entry) }
                    }
                } label: {
                    Image(systemName: "list.bullet.indent").accessibilityLabel(L("目录大纲"))
                }.fixedSize().help(L("目录大纲"))
            }
            IconButton(symbol: "magnifyingglass", help: L("查找")) {
                showFind = true
                findFocused = true
            }
            IconButton(symbol: "square.and.arrow.down", help: L("另存副本")) { saveCopy() }
        }.font(.system(size: 11)).padding(.horizontal, 12).frame(height: 32).background(.bar)
    }

    private var findBar: some View {
        HStack(spacing: 10) {
            TextField(L("查找 PDF 内容"), text: $query)
                .textFieldStyle(.roundedBorder).focused($findFocused)
                .onSubmit { controller.find(query, direction: 1) }
            if controller.findStarted {
                Text(controller.matchCount == 0 ? L("无匹配结果") : "\(controller.matchIndex) / \(controller.matchCount)")
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            IconButton(symbol: "chevron.up", help: L("上一个匹配项")) { controller.find(query, direction: -1) }
                .disabled(query.isEmpty)
            IconButton(symbol: "chevron.down", help: L("下一个匹配项")) { controller.find(query, direction: 1) }
                .disabled(query.isEmpty)
            IconButton(symbol: "xmark", help: L("关闭查找")) { closeFind() }
        }.font(.system(size: 11)).padding(.horizontal, 12).padding(.vertical, 5).background(.bar)
            .onChange(of: query) { _, _ in controller.clearFind() }
            .onExitCommand { closeFind() }
    }

    private func load() {
        controller.load(document.diskData, revision: document.mediaRevision)
        controller.pdfView.setAccessibilityLabel(document.url.lastPathComponent)
        pageInput = String(controller.page)
        password = ""
    }

    private func unlock() {
        controller.unlock(password)
        password = ""
    }

    private func closeFind() {
        showFind = false
        controller.clearFind()
    }

    private func saveCopy() {
        let source = document.url
        let data = document.diskData
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = source.lastPathComponent
        guard panel.runModal() == .OK, let destination = panel.url,
              destination.standardizedFileURL.resolvingSymlinksInPath() != source else { return }
        do { try data.write(to: destination, options: .atomic) }
        catch { NSAlert(error: error).runModal() }
    }
}

@MainActor
final class PDFPreviewController: NSObject, ObservableObject, PDFViewDelegate {
    struct OutlineEntry: Identifiable {
        let id: Int
        let title: String
        let depth: Int
        let destination: PDFDestination
    }

    @Published private(set) var page = 1
    @Published private(set) var pageCount = 0
    @Published private(set) var zoomPercent = 100
    @Published private(set) var locked = false
    @Published private(set) var wrongPassword = false
    @Published private(set) var outline: [OutlineEntry] = []
    @Published private(set) var findStarted = false
    @Published private(set) var matchIndex = 0
    @Published private(set) var matchCount = 0
    private(set) var findQuery = ""

    let pdfView = ReadOnlyPDFView()
    private var revision: Int?
    private var matches: [PDFSelection] = []

    override init() {
        super.init()
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.backgroundColor = .windowBackgroundColor
        pdfView.delegate = self
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(viewChanged), name: .PDFViewPageChanged, object: pdfView)
        center.addObserver(self, selector: #selector(viewChanged), name: .PDFViewScaleChanged, object: pdfView)
    }

    func load(_ data: Data, revision: Int) {
        guard revision != self.revision else { return }
        self.revision = revision
        let previousPage = page
        let previousPosition = pdfView.currentDestination?.point
        clearFind()
        wrongPassword = false
        let pdf = PDFDocument(data: data)
        pdfView.document = pdf
        locked = pdf?.isLocked == true
        updateDocumentMetadata()
        if let pdf, !locked, pdf.pageCount > 0, let target = pdf.page(at: min(previousPage, pdf.pageCount) - 1) {
            if let previousPosition, previousPosition.x.isFinite, previousPosition.y.isFinite {
                pdfView.go(to: PDFDestination(page: target, at: previousPosition))
            } else { pdfView.go(to: target) }
        }
        updatePosition()
    }

    func unlock(_ password: String) {
        guard let pdf = pdfView.document, pdf.isLocked else { return }
        guard pdf.unlock(withPassword: password) else { wrongPassword = true; return }
        wrongPassword = false
        locked = false
        updateDocumentMetadata()
        updatePosition()
    }

    private func updateDocumentMetadata() {
        guard let pdf = pdfView.document, !pdf.isLocked else {
            pageCount = 0
            outline = []
            return
        }
        pageCount = pdf.pageCount
        for index in 0..<pdf.pageCount {
            for annotation in pdf.page(at: index)?.annotations ?? [] where annotation.type == "Widget" {
                annotation.isReadOnly = true
            }
        }
        var entries: [OutlineEntry] = []
        func collect(_ node: PDFOutline, depth: Int) {
            if let title = node.label, !title.isEmpty,
               let destination = node.destination ?? (node.action as? PDFActionGoTo)?.destination {
                entries.append(OutlineEntry(id: entries.count, title: title, depth: depth, destination: destination))
            }
            for index in 0..<node.numberOfChildren {
                if let child = node.child(at: index) { collect(child, depth: depth + 1) }
            }
        }
        if let root = pdf.outlineRoot {
            for index in 0..<root.numberOfChildren {
                if let child = root.child(at: index) { collect(child, depth: 0) }
            }
        }
        outline = entries
        pdfView.applyZoom()
    }

    @objc private func viewChanged() {
        // PDFKit can publish during layout. SwiftUI state updates after that pass.
        DispatchQueue.main.async { [weak self] in self?.updatePosition() }
    }

    private func updatePosition() {
        let pageIndex = pdfView.currentPage.flatMap { pdfView.document?.index(for: $0) } ?? 0
        let currentPage = (0..<pageCount).contains(pageIndex) ? pageIndex + 1 : 1
        if page != currentPage {
            page = currentPage
            pdfView.applyZoom()
        }
        let scale = pdfView.scaleFactor
        if scale.isFinite, scale > 0 {
            let percent = Int((scale * 100).rounded())
            if percent != zoomPercent { zoomPercent = percent }
        }
    }

    func goToPage(_ page: Int) {
        guard page >= 1, page <= pageCount, let target = pdfView.document?.page(at: page - 1) else { return }
        pdfView.go(to: target)
        updatePosition()
    }

    func goToPage(_ input: String) {
        let label = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let page = Int(label), page > 0, page <= pageCount { goToPage(page); return }
        guard !label.isEmpty, let pdf = pdfView.document else { return }
        if let index = (0..<pageCount).first(where: { pdf.page(at: $0)?.label == label }) { goToPage(index + 1) }
    }

    func goToSection(_ entry: OutlineEntry) {
        pdfView.go(to: entry.destination)
        updatePosition()
    }

    func setZoom(_ zoom: ReadOnlyPDFView.Zoom) {
        pdfView.zoomMode = zoom
        pdfView.applyZoom()
        updatePosition()
    }

    func zoom(by direction: Int) {
        let factor = direction > 0 ? 1.2 : 1 / 1.2
        setZoom(.fixed(min(10, max(0.1, pdfView.scaleFactor * factor))))
    }

    func find(_ query: String, direction: Int) {
        guard !query.isEmpty, !locked, let pdf = pdfView.document else { clearFind(); return }
        if !findStarted || findQuery != query {
            findQuery = query
            matches = pdf.findString(query, withOptions: .caseInsensitive)
            matchCount = matches.count
            matchIndex = direction < 0 ? matchCount : min(1, matchCount)
            findStarted = true
        } else if matchCount > 0 {
            matchIndex = (matchIndex - 1 + direction + matchCount) % matchCount + 1
        }
        if matchIndex > 0 {
            let match = matches[matchIndex - 1]
            pdfView.setCurrentSelection(match, animate: true)
            pdfView.go(to: match)
            updatePosition()
        }
    }

    func clearFind() {
        matches = []
        matchCount = 0
        matchIndex = 0
        findStarted = false
        pdfView.clearSelection()
    }

    nonisolated func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["https", "http", "mailto"].contains(scheme) else { return }
        DispatchQueue.main.async { NSWorkspace.shared.open(url) }
    }
}

@MainActor
final class ReadOnlyPDFView: PDFView {
    enum Zoom { case fitWidth, fitPage, fixed(CGFloat) }
    var zoomMode = Zoom.fitWidth
    private var viewport = NSSize.zero

    override func layout() {
        super.layout()
        if viewport != bounds.size {
            viewport = bounds.size
            applyZoom()
        }
    }

    func applyZoom() {
        guard let document, !document.isLocked, document.pageCount > 0,
              let page = currentPage ?? document.page(at: 0), bounds.width > 24, bounds.height > 24 else { return }
        let box = page.bounds(for: displayBox)
        guard box.width > 0, box.height > 0 else { return }
        let width = (bounds.width - 24) / box.width
        let desired: CGFloat
        switch zoomMode {
        case .fitWidth: desired = width
        case .fitPage: desired = min(width, (bounds.height - 24) / box.height)
        case .fixed(let value): desired = value
        }
        let scale = min(10, max(0.1, desired))
        if abs(scaleFactor - scale) > 0.0001 { scaleFactor = scale }
    }
}
