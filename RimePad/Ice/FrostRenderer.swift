import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Turns the chosen backdrop into frosted glass, with the same recipe as Rime on the Mac: a soft blur at
/// quarter resolution, a saturation lift, a white (or, in Dark Mode, dark) veil and a fine grain.
final class FrostRenderer: @unchecked Sendable {
    static let shared = FrostRenderer()

    struct Key: Hashable {
        var backdrop: Backdrop
        var photoVersion: Double
        var pixelWidth: Int
        var pixelHeight: Int
        var dark: Bool
        /// Reduce Transparency is on: make the surface almost solid.
        var solid: Bool
    }

    struct Surface {
        let key: Key
        let frost: CGImage
        let frames: FreezeFrames
        /// A strip of the same frost for the controls, evened out so their text is always readable.
        let slab: CGImage
        /// How much veil text written straight on the frost needs behind it.
        let haze: Double
    }

    private let context = CIContext(options: [.cacheIntermediates: false])
    private let queue = DispatchQueue(label: "Rime.frost", qos: .userInitiated)
    private var cache: [Key: Surface] = [:]
    private var waiting: [Key: [@MainActor (Surface) -> Void]] = [:]

    @MainActor
    static func key(size: CGSize, scale: CGFloat, dark: Bool) -> Key {
        let backdrop = Preferences.backdrop
        return Key(
            backdrop: backdrop, photoVersion: backdrop == .photo ? Preferences.photoVersion : 0,
            pixelWidth: max(Int((size.width * scale).rounded()), 1), pixelHeight: max(Int((size.height * scale).rounded()), 1),
            dark: dark, solid: UIAccessibility.isReduceTransparencyEnabled
        )
    }

    /// Delivers the frost for a window of `size` on the main actor, rendering it in the background the first time.
    @MainActor
    func surface(size: CGSize, scale: CGFloat, dark: Bool, completion: @escaping @MainActor (Surface) -> Void) {
        let key = Self.key(size: size, scale: scale, dark: dark)
        if let cached = cache[key] {
            completion(cached)
            return
        }
        if waiting[key] != nil {
            waiting[key]?.append(completion)
            return
        }
        waiting[key] = [completion]
        let photo = Preferences.photoURL
        queue.async {
            let frosted = self.frosted(key, photo: photo)
            let surface = Surface(
                key: key, frost: self.renderFrost(frosted, key), frames: FreezeFrames(size: size),
                slab: self.render(IceCut.slab(from: frosted, dark: key.dark, in: self.context), at: IceCut.slabSize, grain: 0.05),
                haze: IceCut.veilNeeded(on: frosted, dark: key.dark, in: self.context)
            )
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if self.cache.count > 3 { self.cache.removeAll() }
                    self.cache[key] = surface
                    for callback in self.waiting.removeValue(forKey: key) ?? [] { callback(surface) }
                }
            }
        }
    }

    /// Renders ahead of time, so the first freeze starts at once.
    @MainActor
    func prewarm(size: CGSize, scale: CGFloat, dark: Bool) {
        guard size.width > 0, size.height > 0 else { return }
        surface(size: size, scale: scale, dark: dark) { _ in }
    }

    /// A small tile of frost, for Settings.
    func preview(of backdrop: Backdrop, size: CGSize, scale: CGFloat, dark: Bool) async -> UIImage {
        let key = Key(
            backdrop: backdrop, photoVersion: 0,
            pixelWidth: Int(size.width * scale), pixelHeight: Int(size.height * scale), dark: dark, solid: false
        )
        let photo = Preferences.photoURL
        return await withCheckedContinuation { continuation in
            queue.async {
                let image = self.renderFrost(self.frosted(key, photo: photo), key)
                continuation.resume(returning: UIImage(cgImage: image, scale: scale, orientation: .up))
            }
        }
    }

    /// The backdrop, blurred and veiled, at quarter resolution.
    private func frosted(_ key: Key, photo: URL) -> CIImage {
        let full = CGRect(x: 0, y: 0, width: key.pixelWidth, height: key.pixelHeight)
        // Blur at quarter resolution: frost is soft anyway, and it keeps the render instant.
        let small = CGRect(x: 0, y: 0, width: max((full.width / 4).rounded(), 1), height: max((full.height / 4).rounded(), 1))
        let picture = key.backdrop == .photo ? CIImage(contentsOf: photo, options: [.applyOrientationProperty: true]) : nil
        let base = picture.map { fill($0, in: small) } ?? paint(key.backdrop == .photo ? .dawn : key.backdrop, in: small)

        // The longer side sets the blur, so the ice looks the same turned either way.
        let sigma = Double(max(small.width, small.height)) * 0.0275
        let blurred = base.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: small)
        let vivid = CIFilter.colorControls()
        vivid.inputImage = blurred
        vivid.saturation = key.dark ? 1.2 : 1.35
        let veilAlpha: CGFloat = key.solid ? 0.86 : (key.dark ? 0.52 : 0.46)
        let veil = key.dark
            ? CIColor(red: 0.08, green: 0.085, blue: 0.10, alpha: veilAlpha)
            : CIColor(red: 1, green: 1, blue: 1, alpha: veilAlpha)
        return CIImage(color: veil).cropped(to: small).composited(over: vivid.outputImage!)
    }

    private func renderFrost(_ frosted: CIImage, _ key: Key) -> CGImage {
        render(frosted, at: CGSize(width: key.pixelWidth, height: key.pixelHeight), grain: key.dark ? 0.09 : 0.11)
    }

    private func render(_ image: CIImage, at size: CGSize, grain amount: Float) -> CGImage {
        let rect = CGRect(origin: .zero, size: size)
        let upscaled = image
            .transformed(by: CGAffineTransform(scaleX: size.width / image.extent.width, y: size.height / image.extent.height))
            .clampedToExtent()
            .cropped(to: rect)
        let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        return context.createCGImage(grain(upscaled, in: rect, amount: amount), from: rect, format: .RGBA8, colorSpace: space)!
    }

    /// A photo, filling the window the way a Home Screen wallpaper does.
    private func fill(_ image: CIImage, in rect: CGRect) -> CIImage {
        let extent = image.extent
        let scale = max(rect.width / extent.width, rect.height / extent.height)
        let scaled = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY).concatenating(CGAffineTransform(scaleX: scale, y: scale)))
        let centred = scaled.transformed(by: CGAffineTransform(translationX: (rect.width - scaled.extent.width) / 2, y: (rect.height - scaled.extent.height) / 2))
        return centred.cropped(to: rect)
    }

    /// One of Rime's own skies: a wash from top to bottom with a few soft glows over it.
    private func paint(_ backdrop: Backdrop, in rect: CGRect) -> CIImage {
        let palette = Palette.of(backdrop)
        let wash = CIFilter.linearGradient()
        wash.point0 = CGPoint(x: 0, y: rect.height)
        wash.point1 = CGPoint(x: 0, y: 0)
        wash.color0 = palette.top
        wash.color1 = palette.bottom
        var image = wash.outputImage!.cropped(to: rect)
        let reach = max(rect.width, rect.height)
        for glow in palette.glows {
            let radial = CIFilter.radialGradient()
            radial.center = CGPoint(x: glow.x * rect.width, y: (1 - glow.y) * rect.height)
            radial.radius0 = 0
            radial.radius1 = Float(glow.radius * reach)
            radial.color0 = glow.color
            radial.color1 = CIColor(red: glow.color.red, green: glow.color.green, blue: glow.color.blue, alpha: 0)
            image = radial.outputImage!.cropped(to: rect).composited(over: image)
        }
        return image
    }

    /// A fine grain, one point per grain, so the surface reads as frosted glass rather than a flat blur.
    private func grain(_ image: CIImage, in rect: CGRect, amount: Float) -> CIImage {
        let half = CGRect(x: 0, y: 0, width: (rect.width / 2).rounded(.up), height: (rect.height / 2).rounded(.up))
        let gray = CIFilter.colorMatrix()
        gray.inputImage = CIFilter.randomGenerator().outputImage!.cropped(to: half)
        gray.rVector = CIVector(x: 1, y: 0, z: 0, w: 0)
        gray.gVector = CIVector(x: 1, y: 0, z: 0, w: 0)
        gray.bVector = CIVector(x: 1, y: 0, z: 0, w: 0)
        gray.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        gray.biasVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        // Keep the noise just inside 0…1: on some GPUs a grain of exactly 0 or 1 blends to a black speck.
        let clamp = CIFilter.colorClamp()
        clamp.inputImage = gray.outputImage!
        clamp.minComponents = CIVector(x: 0.02, y: 0.02, z: 0.02, w: 1)
        clamp.maxComponents = CIVector(x: 0.98, y: 0.98, z: 0.98, w: 1)
        let noise = clamp.outputImage!.samplingNearest().transformed(by: CGAffineTransform(scaleX: 2, y: 2)).cropped(to: rect)
        let soft = CIFilter.softLightBlendMode()
        soft.inputImage = noise
        soft.backgroundImage = image
        let mix = CIFilter.dissolveTransition()
        mix.inputImage = image
        mix.targetImage = soft.outputImage!
        mix.time = amount
        return mix.outputImage!.cropped(to: rect)
    }
}

/// The colours of Rime's built-in skies. Positions run from the top left, as fractions of the window.
private struct Palette {
    struct Glow {
        var x: CGFloat
        var y: CGFloat
        var radius: CGFloat
        var color: CIColor
    }

    var top: CIColor
    var bottom: CIColor
    var glows: [Glow]

    private static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CIColor {
        CIColor(red: red, green: green, blue: blue)
    }

    static func of(_ backdrop: Backdrop) -> Palette {
        switch backdrop {
        case .dawn, .photo:
            // Lavender sky, a peach glow low on both sides: close to the Mac's default wallpaper.
            Palette(top: rgb(0.66, 0.73, 0.90), bottom: rgb(0.80, 0.77, 0.80), glows: [
                Glow(x: 0.08, y: 0.50, radius: 0.42, color: rgb(1.00, 0.78, 0.60)),
                Glow(x: 0.94, y: 0.60, radius: 0.36, color: rgb(0.99, 0.74, 0.64)),
                Glow(x: 0.78, y: 0.08, radius: 0.45, color: rgb(0.58, 0.70, 0.96)),
                Glow(x: 0.35, y: 0.96, radius: 0.40, color: rgb(0.70, 0.72, 0.82)),
            ])
        case .glacier:
            Palette(top: rgb(0.56, 0.76, 0.92), bottom: rgb(0.84, 0.92, 0.97), glows: [
                Glow(x: 0.12, y: 0.30, radius: 0.42, color: rgb(0.50, 0.82, 0.86)),
                Glow(x: 0.86, y: 0.55, radius: 0.40, color: rgb(0.92, 0.97, 1.00)),
                Glow(x: 0.80, y: 0.06, radius: 0.40, color: rgb(0.42, 0.58, 0.90)),
                Glow(x: 0.22, y: 0.92, radius: 0.38, color: rgb(0.66, 0.88, 0.92)),
            ])
        case .dusk:
            Palette(top: rgb(0.44, 0.45, 0.76), bottom: rgb(0.96, 0.72, 0.68), glows: [
                Glow(x: 0.86, y: 0.24, radius: 0.42, color: rgb(0.72, 0.54, 0.90)),
                Glow(x: 0.10, y: 0.60, radius: 0.40, color: rgb(0.98, 0.60, 0.70)),
                Glow(x: 0.70, y: 0.92, radius: 0.38, color: rgb(1.00, 0.80, 0.56)),
            ])
        case .sage:
            Palette(top: rgb(0.70, 0.80, 0.72), bottom: rgb(0.93, 0.89, 0.78), glows: [
                Glow(x: 0.16, y: 0.24, radius: 0.42, color: rgb(0.56, 0.72, 0.60)),
                Glow(x: 0.86, y: 0.42, radius: 0.38, color: rgb(0.78, 0.90, 0.82)),
                Glow(x: 0.35, y: 0.90, radius: 0.38, color: rgb(0.97, 0.86, 0.68)),
            ])
        }
    }
}
