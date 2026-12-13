import UIKit
import PDFKit
import PencilKit

/// The pen's colours: those of a four-colour ballpoint, dark enough to write with on white paper.
enum InkColor: String, CaseIterable, Identifiable {
    case black, blue, red, green

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var color: UIColor {
        switch self {
        case .black: UIColor(red: 0.11, green: 0.11, blue: 0.13, alpha: 1)
        case .blue: UIColor(red: 0.09, green: 0.31, blue: 0.80, alpha: 1)
        case .red: UIColor(red: 0.83, green: 0.16, blue: 0.14, alpha: 1)
        case .green: UIColor(red: 0.08, green: 0.53, blue: 0.26, alpha: 1)
        }
    }

    var swatchImage: UIImage { color.swatch(diameter: 20) }
}

/// The pen, with PencilKit: every page gets a canvas laid over it, so writing with Apple Pencil feels as it does
/// in Notes (pressure, tilt, palm rejection, no lag) and the page underneath never has to redraw.
///
/// In the file every stroke is a standard ink annotation, so Preview and other PDF apps show it. Each one also
/// carries its PencilKit stroke, so Rime gets the exact ink back when it opens the file again.
@MainActor
final class InkLayer: NSObject, PDFPageOverlayViewProvider, PKCanvasViewDelegate {
    /// A fine pen, measured on the page.
    nonisolated static let penWidth: CGFloat = 2.2
    /// Above this zoom, ink is drawn at this resolution and enlarged, to keep the canvases' memory in check.
    private static let sharpestZoom: CGFloat = 3

    var tool: Tool = .select { didSet { applyTool() } }
    var color: UIColor = InkColor.black.color { didSet { applyTool() } }
    /// Writing or rubbing out began (true) or ended (false).
    var onStroke: (Bool) -> Void = { _ in }
    /// The ink on a page changed.
    var onChange: (PDFPage) -> Void = { _ in }

    private var pages: [ObjectIdentifier: PageInk] = [:]
    /// How far the canvases zoom in, to match the page's size on screen.
    private var resolution: CGFloat = 1
    private var zoomWork: DispatchWorkItem?

    /// Another document: its pages bring their own ink.
    func reset() {
        pages.removeAll()
    }

    func drawing(for page: PDFPage) -> PKDrawing? {
        pages[ObjectIdentifier(page)]?.ink
    }

    // MARK: Canvases over the pages

    nonisolated func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> UIView? {
        MainActor.assumeIsolated { pageInk(for: page) }
    }

    private func pageInk(for page: PDFPage) -> PageInk {
        if let pageInk = pages[ObjectIdentifier(page)] { return pageInk }
        let pageInk = PageInk(page: page)
        let canvas = pageInk.canvas
        canvas.drawingPolicy = drawingPolicy
        canvas.tool = pencilKitTool
        canvas.delegate = self
        pageInk.isUserInteractionEnabled = tool.inks
        pageInk.resolution = resolution
        pages[ObjectIdentifier(page)] = pageInk
        // The page's ink moves out of the PDF onto the canvas, which draws it from now on.
        let annotations = page.annotations.filter(Ink.isInk)
        if !annotations.isEmpty {
            pageInk.waiting = PKDrawing(strokes: annotations.flatMap { Ink.strokes(from: $0, on: page) })
            annotations.forEach(page.removeAnnotation)
        }
        return pageInk
    }

    private var pencilKitTool: PKTool {
        tool == .eraser ? PKEraserTool(.vector) : PKInkingTool(.pen, color: color, width: Self.penWidth)
    }

    /// Fingers write too, unless “Only Draw with Apple Pencil” is on. (PencilKit's own default leaves that
    /// setting to its tool palette, which Rime doesn't show.)
    private var drawingPolicy: PKCanvasViewDrawingPolicy {
        UIPencilInteraction.prefersPencilOnlyDrawing ? .pencilOnly : .anyInput
    }

    /// Picks up a new tool or colour, and “Only Draw with Apple Pencil” in case it changed.
    func applyTool() {
        let pencilKitTool = pencilKitTool
        let drawingPolicy = drawingPolicy
        for pageInk in pages.values {
            pageInk.isUserInteractionEnabled = tool.inks
            pageInk.canvas.drawingPolicy = drawingPolicy
            pageInk.canvas.tool = pencilKitTool
        }
    }

    /// The pages are shown at a new size: once the zoom settles, the canvases draw their ink at that size, so
    /// it's as sharp as the page itself instead of an enlarged picture.
    func zoomed(to scale: CGFloat) {
        let resolution = min(max((scale * 4).rounded(.up) / 4, 1), Self.sharpestZoom)
        zoomWork?.cancel()
        guard resolution != self.resolution else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.resolution = resolution
                self.pages.values.forEach { $0.resolution = resolution }
            }
        }
        zoomWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    // MARK: PKCanvasViewDelegate

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        onStroke(true)
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        onStroke(false)
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard let canvas = canvasView as? PageCanvas, !canvas.isLoading, let page = canvas.page else { return }
        onChange(page)
    }

    // MARK: Saving

    /// The ink on every page Rime has shown, as ink annotations for the file, by page index.
    func annotationsForSaving(in document: PDFDocument) -> [(index: Int, annotation: PDFAnnotation)] {
        var items: [(index: Int, annotation: PDFAnnotation)] = []
        for pageInk in pages.values {
            guard let page = pageInk.canvas.page else { continue }
            let index = document.index(for: page)
            guard index != NSNotFound else { continue }
            for stroke in pageInk.ink.strokes {
                if let annotation = Ink.annotation(for: stroke, on: page) { items.append((index, annotation)) }
            }
        }
        return items
    }
}

/// What lies over a page: a plain view PDFKit sizes to the page, holding the PencilKit canvas.
///
/// PDFKit shows pages bigger or smaller by scaling them, and a canvas scaled along with them would have its ink
/// drawn at the page's own size and then enlarged, which looks soft. So the canvas zooms in with PencilKit's own
/// zoom to the size the page has on screen, and is scaled back down to fit; and it draws at the screen's pixel
/// density, not the one pixel per point PDFKit's page views pass down. PencilKit then draws every stroke at full
/// screen resolution. Strokes stay in page points throughout.
final class PageInk: UIView {
    let canvas: PageCanvas
    /// Strokes from the file, until the canvas has its size: PencilKit doesn't draw strokes it got before.
    var waiting: PKDrawing?
    /// How far the canvas zooms in.
    var resolution: CGFloat = 1 {
        didSet { if resolution != oldValue { layoutCanvas() } }
    }
    private var laidOutSize = CGSize.zero

    /// The page's ink, whether or not the canvas has shown it yet.
    var ink: PKDrawing { waiting ?? canvas.drawing }

    init(page: PDFPage) {
        canvas = PageCanvas(page: page)
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.showsVerticalScrollIndicator = false
        canvas.showsHorizontalScrollIndicator = false
        canvas.bouncesZoom = false
        canvas.overrideUserInterfaceStyle = .light   // ink keeps its colour on white paper, in Dark Mode too
        addSubview(canvas)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != laidOutSize { layoutCanvas() }
        matchScreen()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        matchScreen()
    }

    /// PDFKit's page views draw at one pixel per point and hand that down to whatever lies on them, so PencilKit
    /// would draw ink at a quarter of the screen's pixels. The canvas gets the screen's own scale instead.
    private func matchScreen() {
        guard let scale = window?.screen.scale ?? window?.traitCollection.displayScale, scale > 0 else { return }
        var views: [UIView] = [self]
        while let view = views.popLast() {
            if view.contentScaleFactor != scale { view.contentScaleFactor = scale }
            views.append(contentsOf: view.subviews)
        }
    }

    private func layoutCanvas() {
        let size = bounds.size
        guard size.width > 1, size.height > 1 else { return }
        laidOutSize = size
        let zoom = resolution
        canvas.transform = .identity
        canvas.frame = CGRect(x: 0, y: 0, width: size.width * zoom, height: size.height * zoom)
        canvas.contentSize = size
        canvas.minimumZoomScale = zoom
        canvas.maximumZoomScale = zoom
        canvas.zoomScale = zoom
        canvas.contentOffset = .zero
        canvas.transform = CGAffineTransform(scaleX: 1 / zoom, y: 1 / zoom)
        canvas.center = CGPoint(x: size.width / 2, y: size.height / 2)
        if let waiting {
            self.waiting = nil
            canvas.isLoading = true
            canvas.drawing = waiting
            canvas.isLoading = false
        }
    }
}

/// A canvas that knows its page.
final class PageCanvas: PKCanvasView {
    weak var page: PDFPage?
    /// The drawing is being set from the file, not changed by hand.
    var isLoading = false

    init(page: PDFPage) {
        self.page = page
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// Turning PencilKit strokes into PDF ink annotations and back.
enum Ink {
    private static let strokeKey = PDFAnnotationKey(rawValue: "/RimeInk")
    private static let originKey = PDFAnnotationKey(rawValue: "/RimeInkOrigin")

    static func isInk(_ annotation: PDFAnnotation) -> Bool { Markup.kind(of: annotation) == "Ink" }

    /// A stroke as an ink annotation: its line for other apps, the stroke itself for Rime.
    static func annotation(for stroke: PKStroke, on page: PDFPage) -> PDFAnnotation? {
        var lines: [[CGPoint]] = []
        var widths: [CGFloat] = []
        let scale = sqrt(abs(stroke.transform.a * stroke.transform.d - stroke.transform.b * stroke.transform.c))
        for range in stroke.maskedPathRanges {   // the parts not rubbed out
            var line: [CGPoint] = []
            for point in stroke.path.interpolatedPoints(in: range, by: .distance(1)) {
                line.append(pagePoint(point.location.applying(stroke.transform), on: page))
                widths.append(point.size.width * scale)
            }
            if !line.isEmpty { lines.append(line) }
        }
        guard let first = lines.first?.first else { return nil }
        let width = widths.isEmpty ? InkLayer.penWidth : lineWidth(ofPointSize: widths.reduce(0, +) / CGFloat(widths.count))
        var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
        for point in lines.joined() {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        let bounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).insetBy(dx: -width * 2, dy: -width * 2)
        let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        for line in lines {
            // An ink annotation's paths are measured from the corner of its bounds.
            let path = UIBezierPath()
            path.move(to: CGPoint(x: line[0].x - bounds.minX, y: line[0].y - bounds.minY))
            for point in line.dropFirst() { path.addLine(to: CGPoint(x: point.x - bounds.minX, y: point.y - bounds.minY)) }
            if line.count == 1 { path.addLine(to: CGPoint(x: line[0].x - bounds.minX + 0.01, y: line[0].y - bounds.minY)) }
            annotation.add(path)
        }
        let border = PDFBorder()
        border.lineWidth = width
        annotation.border = border
        annotation.color = stroke.ink.color
        _ = annotation.setValue(PKDrawing(strokes: [stroke]).dataRepresentation().base64EncodedString(), forAnnotationKey: strokeKey)
        _ = annotation.setValue("\(bounds.minX) \(bounds.minY)", forAnnotationKey: originKey)
        return annotation
    }

    /// An ink annotation as strokes: exactly as written if Rime wrote it, otherwise an even line like the original.
    static func strokes(from annotation: PDFAnnotation, on page: PDFPage) -> [PKStroke] {
        if let text = annotation.value(forAnnotationKey: strokeKey) as? String,
           let data = Data(base64Encoded: text), let drawing = try? PKDrawing(data: data) {
            var strokes = drawing.strokes
            // Another app may have moved or recoloured it since.
            var shift = CGAffineTransform.identity
            if let origin = annotation.value(forAnnotationKey: originKey) as? String {
                let numbers = origin.split(separator: " ").compactMap { Double($0) }
                if numbers.count == 2 {
                    let was = canvasPoint(CGPoint(x: numbers[0], y: numbers[1]), on: page)
                    let now = canvasPoint(annotation.bounds.origin, on: page)
                    if hypot(now.x - was.x, now.y - was.y) > 0.5 { shift = CGAffineTransform(translationX: now.x - was.x, y: now.y - was.y) }
                }
            }
            for i in strokes.indices {
                strokes[i].transform = strokes[i].transform.concatenating(shift)
                if !strokes[i].ink.color.matches(annotation.color) {
                    strokes[i].ink = PKInk(strokes[i].ink.inkType, color: annotation.color)
                }
            }
            return strokes
        }
        let size = pointSize(forLineWidth: max(annotation.border?.lineWidth ?? 1, 0.5))
        let origin = annotation.bounds.origin
        return (annotation.paths ?? []).compactMap { path in
            let points = Self.points(of: path).map { canvasPoint(CGPoint(x: $0.x + origin.x, y: $0.y + origin.y), on: page) }
            guard !points.isEmpty else { return nil }
            let strokePoints = points.enumerated().map { index, point in
                PKStrokePoint(location: point, timeOffset: Double(index) * 0.01, size: CGSize(width: size, height: size),
                              opacity: 1, force: 0, azimuth: 0, altitude: .pi / 2, secondaryScale: 1)
            }
            return PKStroke(ink: PKInk(.monoline, color: annotation.color), path: PKStrokePath(controlPoints: strokePoints, creationDate: Date()))
        }
    }

    // A PencilKit point's size isn't the width of the line it draws: measured, the line is about twice the size
    // less 3.5 points, so a size of 2 is a faint hairline and a 2-point line needs 2.75.

    private static func lineWidth(ofPointSize size: CGFloat) -> CGFloat {
        max(size * 2 - 3.5, 0.5)
    }

    private static func pointSize(forLineWidth width: CGFloat) -> CGFloat {
        (width + 3.5) / 2
    }

    private static func points(of path: UIBezierPath) -> [CGPoint] {
        var points: [CGPoint] = []
        path.cgPath.applyWithBlock { element in
            let element = element.pointee
            switch element.type {
            case .moveToPoint, .addLineToPoint: points.append(element.points[0])
            case .addQuadCurveToPoint: points.append(element.points[1])
            case .addCurveToPoint: points.append(element.points[2])
            default: break
            }
        }
        return points
    }

    // A page's canvas covers the page as it's shown: measured in points from the top left, turned with the page.

    static func pagePoint(_ point: CGPoint, on page: PDFPage) -> CGPoint {
        let box = page.bounds(for: .cropBox)
        let (u, v) = (point.x, point.y)
        let (a, b): (CGFloat, CGFloat) = switch ((page.rotation % 360) + 360) % 360 {
        case 90: (v, u)
        case 180: (box.width - u, v)
        case 270: (box.width - v, box.height - u)
        default: (u, box.height - v)
        }
        return CGPoint(x: box.minX + a, y: box.minY + b)
    }

    static func canvasPoint(_ point: CGPoint, on page: PDFPage) -> CGPoint {
        let box = page.bounds(for: .cropBox)
        let (a, b) = (point.x - box.minX, point.y - box.minY)
        return switch ((page.rotation % 360) + 360) % 360 {
        case 90: CGPoint(x: b, y: a)
        case 180: CGPoint(x: box.width - a, y: b)
        case 270: CGPoint(x: box.height - b, y: box.width - a)
        default: CGPoint(x: a, y: box.height - b)
        }
    }
}

extension UIColor {
    /// A dot of the colour, for menus.
    func swatch(diameter: CGFloat) -> UIImage {
        let size = CGSize(width: diameter, height: diameter)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let dot = UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1))
            self.setFill()
            dot.fill()
            UIColor.black.withAlphaComponent(0.12).setStroke()
            dot.lineWidth = 0.5
            dot.stroke()
        }.withRenderingMode(.alwaysOriginal)
    }
}
