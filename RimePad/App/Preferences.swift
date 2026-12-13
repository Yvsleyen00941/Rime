import UIKit
import ImageIO
import UniformTypeIdentifiers

/// What happens to the status bar and Home indicator while a PDF is frozen in place.
enum BarsWhileReading: String, CaseIterable, Identifiable {
    case hide, show

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hide: "Hide while reading"
        case .show: "Keep visible"
        }
    }

    var explanation: String {
        switch self {
        case .hide: "While you read, the status bar and Home indicator step out of the way, and the page has the whole screen."
        case .show: "The status bar and Home indicator stay on the ice. Pages keep clear of them and fade softly where they meet."
        }
    }
}

/// What the ice is made of. iPadOS keeps the Home Screen wallpaper to itself, so Rime freezes one of
/// its own skies, or a photo you pick (your wallpaper, say).
enum Backdrop: String, CaseIterable, Identifiable {
    case dawn, glacier, dusk, sage, photo

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum Preferences {
    static let barsKey = "barsWhileReading"
    static let backdropKey = "iceBackdrop"
    static let photoVersionKey = "icePhotoVersion"

    static var bars: BarsWhileReading {
        BarsWhileReading(rawValue: UserDefaults.standard.string(forKey: barsKey) ?? "") ?? .hide
    }

    /// The chosen backdrop; Dawn if the photo has gone missing.
    static var backdrop: Backdrop {
        let chosen = Backdrop(rawValue: UserDefaults.standard.string(forKey: backdropKey) ?? "") ?? .dawn
        return chosen == .photo && !hasPhoto ? .dawn : chosen
    }

    /// Changes whenever a new photo is picked, so the frost made from the old one isn't reused.
    static var photoVersion: Double { UserDefaults.standard.double(forKey: photoVersionKey) }

    static var photoURL: URL {
        URL.applicationSupportDirectory.appending(path: "Ice", directoryHint: .isDirectory).appending(path: "Backdrop.jpg")
    }

    static var hasPhoto: Bool { FileManager.default.fileExists(atPath: photoURL.path) }

    /// Keeps a copy of a picked photo and freezes it from now on. It's scaled down first:
    /// frost is soft, so 2,400 pixels is plenty.
    static func savePhoto(_ data: Data) throws {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2400,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let url = photoURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: photoVersionKey)
        UserDefaults.standard.set(Backdrop.photo.rawValue, forKey: backdropKey)
    }
}

/// Runs `body` on the main actor, after `delay` seconds if given.
func onMain(after delay: TimeInterval = 0, _ body: @escaping @MainActor () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
        MainActor.assumeIsolated { body() }
    }
}
