import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct ImageFilePreview: View {
    @ObservedObject var document: LocalFileDocument
    @ObservedObject var controller: ImagePreviewController

    var body: some View {
        VStack(spacing: 0) {
            if let error = document.mediaError {
                MediaPreviewMessage(text: error)
            } else if let dimensions = controller.dimensions {
                NativeMediaView(view: controller.scrollView)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                HStack(spacing: 12) {
                    IconButton(symbol: "minus.magnifyingglass", help: L("缩小")) { controller.zoom(by: -1) }
                    Menu {
                        Button(L("适合窗口")) { controller.setZoom(nil) }
                        ForEach([0.2, 0.5, 1, 2, 5, 10], id: \.self) { scale in
                            Button("\(Int(scale * 100))%") { controller.setZoom(scale) }
                        }
                    } label: {
                        Text(controller.zoom.map { "\(Int(($0 * 100).rounded()))%" } ?? L("适合窗口"))
                    }.fixedSize()
                    IconButton(symbol: "plus.magnifyingglass", help: L("放大")) { controller.zoom(by: 1) }
                    IconButton(symbol: "doc.on.doc", help: L("复制图片")) { controller.copyImage(nil) }
                    Spacer()
                    Text("\(dimensions.width) × \(dimensions.height)")
                    Text(ByteCountFormatter.string(fromByteCount: Int64(document.diskData.count), countStyle: .file))
                }.padding(.horizontal, 12).frame(height: 30)
                    .font(.system(size: 11)).foregroundStyle(.secondary).background(.bar)
            } else {
                MediaPreviewMessage(text: L("无法显示此图片。"))
            }
        }
        .onAppear(perform: load)
        .onChange(of: document.mediaRevision) { _, _ in load() }
    }

    private func load() {
        controller.load(document.diskData, kind: document.mediaKind ?? .image, revision: document.mediaRevision)
        controller.scrollView.setAccessibilityLabel(document.url.lastPathComponent)
    }
}

struct NativeMediaView: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct MediaPreviewMessage: View {
    let text: String
    var body: some View {
        ContentUnavailableView {
            Label(text, systemImage: "exclamationmark.circle")
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor
final class ImagePreviewController: ObservableObject {
    @Published private(set) var dimensions: (width: Int, height: Int)?
    @Published private(set) var zoom: CGFloat?
    let scrollView = ImagePreviewScrollView()
    private var revision: Int?
    private static let zoomSteps: [CGFloat] = [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1, 1.5, 2, 3, 5, 7, 10, 15, 20]

    init() { scrollView.controller = self }

    func load(_ data: Data, kind: FileMediaKind, revision: Int) {
        guard revision != self.revision else { return }
        self.revision = revision
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        let imageType = source.flatMap { CGImageSourceGetType($0) }.flatMap { UTType($0 as String) }
        let allowed = kind == .svg ? SVGRoot.isSVG(data) : imageType?.conforms(to: .image) == true
        guard allowed, let image = NSImage(data: data), image.isValid,
              image.size.width.isFinite, image.size.height.isFinite,
              (1...CGFloat(Int32.max)).contains(image.size.width), (1...CGFloat(Int32.max)).contains(image.size.height) else {
            dimensions = nil
            scrollView.setImage(nil, baseSize: .zero)
            return
        }
        let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
        let orientation = properties?[kCGImagePropertyOrientation] as? Int ?? 1
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? Int(image.size.width.rounded())
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? Int(image.size.height.rounded())
        let rotated = (5...8).contains(orientation)
        dimensions = rotated ? (height, width) : (width, height)
        scrollView.setImage(image, baseSize: rotated ? NSSize(width: height, height: width) : NSSize(width: width, height: height))
    }

    func setZoom(_ value: CGFloat?) {
        zoom = value.map { min(20, max(0.1, $0)) }
        scrollView.resizeImage()
    }

    func zoom(by direction: Int) {
        let current = zoom ?? scrollView.fitScale
        let step = direction > 0 ? Self.zoomSteps.first { $0 > current } : Self.zoomSteps.last { $0 < current }
        if let step { setZoom(step) }
    }

    func copyImage(_ sender: Any?) {
        guard let image = scrollView.imageView.image else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }
}

private final class SVGRoot: NSObject, XMLParserDelegate {
    private var found = false

    static func isSVG(_ data: Data) -> Bool {
        let parser = XMLParser(data: data)
        let root = SVGRoot()
        parser.delegate = root
        parser.shouldProcessNamespaces = true
        _ = parser.parse()
        return root.found
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        found = elementName == "svg" && (namespaceURI == "http://www.w3.org/2000/svg" || namespaceURI?.isEmpty != false)
        parser.abortParsing()
    }
}

@MainActor
final class ImagePreviewScrollView: NSScrollView {
    weak var controller: ImagePreviewController?
    let imageView = NSImageView()
    private let canvas = NSView()
    private var baseSize = NSSize.zero
    private var lastViewport = NSSize.zero

    var fitScale: CGFloat {
        guard baseSize.width > 0, baseSize.height > 0 else { return 1 }
        let viewport = contentView.bounds.size
        return min(1, max(0.001, min((viewport.width - 32) / baseSize.width, (viewport.height - 32) / baseSize.height)))
    }

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        hasHorizontalScroller = true
        scrollerStyle = .overlay
        imageView.imageScaling = .scaleAxesIndependently
        imageView.animates = true
        canvas.addSubview(imageView)
        canvas.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(clicked)))
        documentView = canvas
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }

    override func layout() {
        super.layout()
        if lastViewport != contentView.bounds.size { resizeImage() }
    }

    func setImage(_ image: NSImage?, baseSize: NSSize) {
        imageView.image = image
        self.baseSize = baseSize
        resizeImage()
    }

    func resizeImage() {
        let visible = contentView.bounds
        lastViewport = visible.size
        let oldFrame = imageView.frame
        let center = NSPoint(x: oldFrame.width > 0 ? (visible.midX - oldFrame.minX) / oldFrame.width : 0.5,
                             y: oldFrame.height > 0 ? (visible.midY - oldFrame.minY) / oldFrame.height : 0.5)
        let scale = controller?.zoom ?? fitScale
        let size = NSSize(width: baseSize.width * scale, height: baseSize.height * scale)
        let canvasSize = NSSize(width: max(size.width + 32, visible.width), height: max(size.height + 32, visible.height))
        canvas.setFrameSize(canvasSize)
        imageView.frame = NSRect(x: (canvasSize.width - size.width) / 2, y: (canvasSize.height - size.height) / 2,
                                 width: size.width, height: size.height)
        let frame = imageView.frame
        let origin = NSPoint(x: frame.minX + center.x * frame.width - visible.width / 2,
                             y: frame.minY + center.y * frame.height - visible.height / 2)
        contentView.scroll(to: NSPoint(x: max(0, min(origin.x, canvasSize.width - visible.width)),
                                       y: max(0, min(origin.y, canvasSize.height - visible.height))))
        reflectScrolledClipView(contentView)
    }

    @objc private func clicked() {
        window?.makeFirstResponder(self)
        controller?.zoom(by: NSEvent.modifierFlags.contains(.option) ? -1 : 1)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let controller, !event.modifierFlags.intersection([.option, .control]).isEmpty else {
            super.scrollWheel(with: event)
            return
        }
        let scale = controller.zoom ?? fitScale
        if event.scrollingDeltaY != 0 { controller.setZoom(scale * (event.scrollingDeltaY > 0 ? 1.075 : 0.925)) }
    }

    @objc func copy(_ sender: Any?) { controller?.copyImage(sender) }
}
