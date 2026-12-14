import Observation
import SwiftUI

/// The ice currently on screen, for the things that are cut from it: the controls, the menu on selected
/// text, and the ice that grows over the foot of a page.
@MainActor
@Observable
final class Ice {
    static let shared = Ice()

    private(set) var frost: CGImage?
    private(set) var slab: CGImage?
    private(set) var isDark = false
    /// How much to soften the ice behind text written straight on it. Zero for most wallpapers.
    private(set) var haze = 0.0

    func show(_ surface: FrostRenderer.Surface) {
        frost = surface.frost
        slab = surface.slab
        isDark = surface.key.dark
        haze = surface.haze
    }
}

/// A slim piece of the ice beside the page, instead of glass: glass over a white page turns white.
struct IceSlab<Outline: InsettableShape>: View {
    let outline: Outline
    private let ice = Ice.shared

    var body: some View {
        ZStack {
            outline.fill(.thinMaterial)
            if let slab = ice.slab {
                Image(decorative: slab, scale: 2)
                    .resizable()
                    .clipShape(outline)
                    .opacity(0.93)
                    .shadow(color: .black.opacity(ice.isDark ? 0.3 : 0.12), radius: 3, y: 1)
            }
            outline.strokeBorder(.white.opacity(ice.isDark ? 0.2 : 0.55), lineWidth: 0.5)
        }
    }
}

extension IceSlab where Outline == Capsule {
    init() { self.init(outline: Capsule()) }
}

/// Text colours on the ice. Slightly firmer than the system's, since the wallpaper shows through.
@MainActor
enum IceInk {
    static var primary: Color { Ice.shared.isDark ? Color(white: 0.97) : Color(white: 0.1) }
    static var secondary: Color { Ice.shared.isDark ? Color(white: 0.86) : Color(white: 0.25) }
    static var thread: PlatformColor {
        Ice.shared.isDark ? PlatformColor(red: 0.73, green: 0.81, blue: 0.89, alpha: 1) : PlatformColor(red: 0.30, green: 0.50, blue: 0.66, alpha: 1)
    }
}
