import CoreImage

/// Cuts the strip of ice the controls are made of, and works out how much veil text on the ice needs to stay readable.
enum IceCut {
    static let slabSize = CGSize(width: 1200, height: 92)

    /// What darkens the ice behind light text. The iPad's skies are bright even in Dark Mode and need a good deal of it,
    /// so there it's deep blue: near-black would turn their warm colours to mud.
    #if os(macOS)
    static let night = (red: 0.06, green: 0.06, blue: 0.10)
    #else
    static let night = (red: 0.07, green: 0.10, blue: 0.20)
    #endif

    static func shade(dark: Bool, alpha: Double) -> CGColor {
        dark ? CGColor(srgbRed: night.red, green: night.green, blue: night.blue, alpha: alpha) : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha)
    }

    /// The strip near the top of the frost, where most wallpapers have their sky, shrunk to the size of the controls
    /// so it carries the colours of the whole screen. Evened out, so their text is always readable.
    static func slab(from frosted: CIImage, dark: Bool, in context: CIContext) -> CIImage {
        let whole = frosted.extent
        let strip = CGRect(x: whole.width * 0.054, y: whole.height * 0.845, width: whole.width * 0.892, height: whole.height * 0.107).integral
        let piece = frosted.cropped(to: strip).transformed(by: CGAffineTransform(translationX: -strip.minX, y: -strip.minY))
        let needed = veilNeeded(on: piece, dark: dark, in: context)
        return veil(max(needed, dark ? 0.36 : 0.16), dark: dark).cropped(to: piece.extent).composited(over: piece)
    }

    private static func veil(_ alpha: Double, dark: Bool) -> CIImage {
        CIImage(color: dark ? CIColor(red: night.red, green: night.green, blue: night.blue, alpha: alpha) : CIColor(red: 1, green: 1, blue: 1, alpha: alpha))
    }

    /// The thinnest veil that gives the quieter of the two text colours at least 4.5:1 contrast on every part of `image`.
    static func veilNeeded(on image: CIImage, dark: Bool, in context: CIContext) -> Double {
        let text = dark ? 0.86 : 0.25
        let columns = 24, rows = 8
        let small = image.transformed(by: CGAffineTransform(scaleX: CGFloat(columns) / image.extent.width, y: CGFloat(rows) / image.extent.height))
        var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
        context.render(small, toBitmap: &pixels, rowBytes: columns * 4, bounds: CGRect(x: 0, y: 0, width: columns, height: rows),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        let ink = linear(text)
        func readable(_ alpha: Double) -> Bool {
            stride(from: 0, to: pixels.count, by: 4).allSatisfy { i in
                let rgb = (0..<3).map { c -> Double in
                    let veil = dark ? [night.red, night.green, night.blue][c] : 1
                    return linear(Double(pixels[i + c]) / 255 * (1 - alpha) + veil * alpha)
                }
                let ground = 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]
                return (max(ink, ground) + 0.05) / (min(ink, ground) + 0.05) >= 4.5
            }
        }
        return stride(from: 0.0, through: 0.9, by: 0.05).first(where: readable) ?? 0.9
    }
}
