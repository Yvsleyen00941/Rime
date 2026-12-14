#if os(macOS)
import AppKit
#else
import PencilKit
import UIKit
#endif
import PDFKit

/// Gets a PDF ready for a question, and finds the lines an answer is based on.
///
/// Gemini gets the PDF's text plus a picture of the page on screen, not the file. That's quicker, spares the
/// free limit, and means a quoted sentence can be found again on the page.
@MainActor
final class PDFReading {
    /// About 75,000 tokens: hundreds of slides, or a good 100 dense pages around the one being read.
    private static let textLimit = 300_000
    /// Enough around a selected passage to know what it's about.
    private static let nearbyLimit = 14_000
    private static let scanPages = 6

    let pdf: PDFDocument
    private var texts: [String]?
    #if !os(macOS)
    /// What's written on a page with the pen. While a PDF is open that lives on a canvas over the page, not in the PDF.
    var ink: (PDFPage) -> PKDrawing? = { _ in nil }
    #endif

    init(_ pdf: PDFDocument) {
        self.pdf = pdf
    }

    /// How much of the PDF a question is about.
    enum Scope {
        case wholePDF, page, passage
    }

    /// The pages Gemini gets to see for a question asked on `page`, counted from 0. Very long PDFs, and scans,
    /// don't fit whole, so it's the part around the page being read.
    func pages(around page: Int, scope: Scope) async -> ClosedRange<Int> {
        let sizes = await pageTexts().map(\.count)
        let page = clamped(page)
        return switch scope {
        case .page: page...page
        case .passage where isScan: page...page
        case .wholePDF where isScan: Self.window(around: page, count: pdf.pageCount, size: Self.scanPages)
        case .passage: Self.pages(around: page, sizes: sizes, limit: Self.nearbyLimit)
        case .wholePDF: Self.pages(around: page, sizes: sizes, limit: Self.textLimit)
        }
    }

    private var isScan: Bool {
        (texts ?? []).reduce(0) { $0 + $1.count } < pdf.pageCount * 40
    }

    private func clamped(_ page: Int) -> Int { min(max(page, 0), max(pdf.pageCount - 1, 0)) }

    /// What Gemini needs for a question asked on `page`.
    func material(around page: Int, scope: Scope) async -> [Gemini.Part] {
        let texts = await pageTexts()
        let range = await pages(around: page, scope: scope)
        let page = clamped(page)

        if isScan {
            // Nothing to read as text, so Gemini looks at the pages instead.
            var parts: [Gemini.Part] = [.text("This PDF has no readable text, so here are pictures of its pages.")]
            for index in range {
                parts.append(.text("[Page \(index + 1)]"))
                if let picture = picture(of: index) { parts.append(.jpeg(picture)) }
                await Task.yield()
            }
            return parts
        }

        let text = range.map { "[Page \($0 + 1)]\n\(texts[$0])" }.joined(separator: "\n\n")
        let covers = range.count == pdf.pageCount ? "The whole PDF" : "Pages \(range.lowerBound + 1) to \(range.upperBound + 1) of \(pdf.pageCount)"
        var parts: [Gemini.Part] = [.text("\(covers), as text:\n\n\(text)")]
        if let picture = picture(of: page) {
            parts.append(.text("The page on screen, page \(page + 1), as it looks:"))
            parts.append(.jpeg(picture))
        }
        return parts
    }

    private func pageTexts() async -> [String] {
        if let texts { return texts }
        var result: [String] = []
        for index in 0..<pdf.pageCount {
            result.append(pdf.page(at: index)?.string ?? "")
            if index % 12 == 11 { await Task.yield() }
        }
        texts = result
        return result
    }

    private func picture(of index: Int) -> Data? {
        guard let page = pdf.page(at: index) else { return nil }
        var size = page.bounds(for: .cropBox).size
        if page.rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = 1500 / max(size.width, size.height)
        #if os(macOS)
        let image = page.thumbnail(of: CGSize(width: size.width * scale, height: size.height * scale), for: .cropBox)
        return image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?
            .representation(using: .jpeg, properties: [.compressionFactor: 0.72])
        #else
        return Export.picture(of: page, ink: ink(page), scale: scale).jpegData(compressionQuality: 0.72)
        #endif
    }

    /// Grows outwards from `page`, as far as the limit allows.
    static func pages(around page: Int, sizes: [Int], limit: Int) -> ClosedRange<Int> {
        guard sizes.indices.contains(page) else { return 0...0 }
        var lower = page, upper = page, total = sizes[page]
        while true {
            var grew = false
            if upper + 1 < sizes.count, total + sizes[upper + 1] <= limit {
                upper += 1
                total += sizes[upper]
                grew = true
            }
            if lower > 0, total + sizes[lower - 1] <= limit {
                lower -= 1
                total += sizes[lower]
                grew = true
            }
            if !grew { return lower...upper }
        }
    }

    private static func window(around page: Int, count: Int, size: Int) -> ClosedRange<Int> {
        let lower = max(min(page - size / 2, count - size), 0)
        return lower...max(min(lower + size, count) - 1, lower)
    }

    // MARK: Finding a quote

    /// The quoted words on the page they came from. Looks on `page` first, then next to it, then everywhere,
    /// because models sometimes miscount pages.
    func find(_ quote: String, near page: Int) -> PDFSelection? {
        let needle = Self.letters(of: quote).letters
        guard needle.count >= 8 else { return nil }
        let nearby = [page, page - 1, page + 1].filter { (0..<pdf.pageCount).contains($0) }
        let elsewhere = (0..<pdf.pageCount).filter { !nearby.contains($0) }
        if let found = find(needle, on: nearby + elsewhere) { return found }
        // Not word for word: settle for as much of its start as still says where it is.
        for length in [needle.count * 2 / 3, needle.count / 3] where length >= 18 {
            if let found = find(Array(needle.prefix(length)), on: nearby) { return found }
        }
        return nil
    }

    private func find(_ needle: [UInt32], on pages: [Int]) -> PDFSelection? {
        for index in pages {
            guard let page = pdf.page(at: index), let text = page.string, let range = Self.range(of: needle, in: text) else { continue }
            return page.selection(for: range)
        }
        return nil
    }

    static func range(of quote: String, in text: String) -> NSRange? {
        range(of: letters(of: quote).letters, in: text)
    }

    private static func range(of needle: [UInt32], in text: String) -> NSRange? {
        let (letters, places) = letters(of: text)
        guard !needle.isEmpty, letters.count >= needle.count else { return nil }
        for start in 0...(letters.count - needle.count) where letters[start] == needle[0] {
            if letters[start..<(start + needle.count)].elementsEqual(needle) {
                let first = places[start], last = places[start + needle.count - 1]
                return NSRange(location: first.location, length: NSMaxRange(last) - first.location)
            }
        }
        return nil
    }

    /// Only the letters and digits, in lower case, with where each sits in the text. Line breaks, hyphens, quotes
    /// and spaces differ between a PDF and a quote from it, so they don't count.
    private static func letters(of text: String) -> (letters: [UInt32], places: [NSRange]) {
        var letters: [UInt32] = [], places: [NSRange] = []
        var location = 0
        for scalar in text.unicodeScalars {
            let length = scalar.value > 0xFFFF ? 2 : 1
            defer { location += length }
            let place = NSRange(location: location, length: length)
            if scalar.isASCII {
                switch scalar.value {
                case 48...57, 97...122: letters.append(scalar.value)
                case 65...90: letters.append(scalar.value + 32)
                default: continue
                }
                places.append(place)
            } else {
                // Splits ligatures like ﬁ and drops accents, so both sides spell words the same way.
                let plain = String(scalar).decomposedStringWithCompatibilityMapping.lowercased()
                for part in plain.unicodeScalars where CharacterSet.alphanumerics.contains(part) && !part.properties.isDiacritic
                    && part.properties.generalCategory != .nonspacingMark {
                    letters.append(part.value)
                    places.append(place)
                }
            }
        }
        return (letters, places)
    }
}
