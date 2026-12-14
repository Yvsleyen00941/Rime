import UIKit
import PDFKit
import PencilKit

/// What the Export button can make: the PDF with its markup, or the page on screen as an image.
enum ExportFormat: Int, CaseIterable, Identifiable {
    case pdf, png, jpeg

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .pdf: "PDF"
        case .png: "PNG image of this page"
        case .jpeg: "JPEG image of this page"
        }
    }

    var symbol: String {
        switch self {
        case .pdf: "doc.richtext"
        case .png, .jpeg: "photo"
        }
    }
}

enum Export {
    /// Writes the export into a fresh temporary folder, named after the document, ready for the share sheet.
    static func write(_ format: ExportFormat, of document: ReaderDocument, page: PDFPage?, ink: PKDrawing?) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Export-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = document.fileURL.deletingPathExtension().lastPathComponent
        switch format {
        case .pdf:
            let url = folder.appending(path: name + ".pdf")
            try document.fileData().write(to: url)
            return url
        case .png, .jpeg:
            guard let page else { throw CocoaError(.fileWriteUnknown) }
            let url = folder.appending(path: name + (format == .png ? ".png" : ".jpg"))
            try imageData(of: page, ink: ink, as: format).write(to: url)
            return url
        }
    }

    /// The page at about 216 dpi, like the Mac's export.
    private static func imageData(of page: PDFPage, ink: PKDrawing?, as format: ExportFormat) throws -> Data {
        let image = picture(of: page, ink: ink, scale: 3)
        let data = format == .png ? image.pngData() : image.jpegData(compressionQuality: 0.92)
        guard let data else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    /// The page with its markup and what's written on it, `scale` pixels to the point.
    static func picture(of page: PDFPage, ink: PKDrawing?, scale: CGFloat) -> UIImage {
        let box = page.bounds(for: .cropBox)
        var size = CGSize(width: (box.width * scale).rounded(), height: (box.height * scale).rounded())
        if page.rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
        let thumbnail = page.thumbnail(of: size, for: .cropBox)
        let pixels = UIGraphicsImageRendererFormat()
        pixels.scale = 1
        pixels.opaque = true
        return UIGraphicsImageRenderer(size: size, format: pixels).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            thumbnail.draw(in: CGRect(origin: .zero, size: size))
            // The pen's strokes, as crisp as on screen. Ink is drawn for white paper, whatever the appearance.
            if let ink, !ink.strokes.isEmpty {
                var strokes: UIImage?
                UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                    strokes = ink.image(from: CGRect(x: 0, y: 0, width: size.width / scale, height: size.height / scale), scale: scale)
                }
                strokes?.draw(in: CGRect(origin: .zero, size: size))
            }
        }
    }
}
