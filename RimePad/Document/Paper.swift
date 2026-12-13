import UIKit
import PDFKit

/// Paper to write on: Rime's own notebooks, A4 PDFs with plain or lined pages.
/// A notebook says so in its Creator, so Rime knows to bring out the pen and to add pages as you fill them.
enum Paper: String, CaseIterable {
    case lined, plain

    var title: String {
        switch self {
        case .lined: "Lined Paper"
        case .plain: "Plain Paper"
        }
    }

    /// A4, in points.
    static let a4 = CGSize(width: 595.28, height: 841.89)
    private static let creatorPrefix = "Rime Notes"
    /// A page made for inserting still belongs to the PDF it was drawn in, so those are kept around.
    @MainActor private static var sources: [PDFDocument] = []

    /// The paper a notebook was made with; nil for any other PDF.
    static func of(_ pdf: PDFDocument) -> Paper? {
        guard let creator = pdf.documentAttributes?[PDFDocumentAttribute.creatorAttribute] as? String,
              creator.hasPrefix(creatorPrefix) else { return nil }
        return allCases.first { creator.localizedCaseInsensitiveContains($0.rawValue) } ?? .plain
    }

    /// A new notebook: one page, ready to write on.
    func notebook() -> Data {
        pdf(size: Self.a4)
    }

    /// A fresh page for the end of a notebook.
    @MainActor func page(size: CGSize) -> PDFPage? {
        guard let source = PDFDocument(data: pdf(size: size)), let page = source.page(at: 0) else { return nil }
        Self.sources.append(source)
        return page
    }

    private func pdf(size: CGSize) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextCreator as String: "\(Self.creatorPrefix), \(rawValue) paper"]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size), format: format)
        return renderer.pdfData { context in
            context.beginPage()
            draw(in: context.cgContext, size: size)
        }
    }

    /// White, and for lined paper soft blue rules 9 mm apart, as in a ruled notebook.
    private func draw(in context: CGContext, size: CGSize) {
        context.setFillColor(UIColor.white.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        guard self == .lined else { return }
        let spacing: CGFloat = 25.5
        var y: CGFloat = 76
        while y < size.height - 30 {
            context.move(to: CGPoint(x: 0, y: y))
            context.addLine(to: CGPoint(x: size.width, y: y))
            y += spacing
        }
        context.setStrokeColor(UIColor(red: 0.56, green: 0.69, blue: 0.86, alpha: 0.75).cgColor)
        context.setLineWidth(0.6)
        context.strokePath()
    }
}
