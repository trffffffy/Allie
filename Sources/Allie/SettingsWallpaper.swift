import AppKit
import ImageIO
import SwiftUI

/// Bundled artwork used only in the Settings previews.
enum SettingsWallpaper: String, CaseIterable, Identifiable {
    case portal = "Portal"
    case sunrise = "Sunrise"
    case moon = "Moon"
    case cloud = "Cloud"
    case countryside = "Countryside"
    case ocean = "Ocean"
    case voyage = "Voyage"
    case duskBloom = "dusk-bloom"
    case glassFolds = "glass-folds"
    case meshFlow = "mesh-flow"
    case silk = "silk"
    case studioHorizon = "studio-horizon"

    var id: Self { self }
    var title: String {
        switch self {
        case .duskBloom: "Dusk Bloom"
        case .glassFolds: "Glass Folds"
        case .meshFlow: "Mesh Flow"
        case .studioHorizon: "Studio Horizon"
        default: rawValue
        }
    }

    private var fileExtension: String {
        switch self {
        case .duskBloom, .glassFolds, .meshFlow, .silk, .studioHorizon: "png"
        default: "jpg"
        }
    }

    @MainActor private static let thumbnails = NSCache<NSString, NSImage>()

    @MainActor var thumbnail: NSImage? {
        if let image = Self.thumbnails.object(forKey: rawValue as NSString) { return image }
        let bundled = Bundle.main.url(forResource: rawValue, withExtension: fileExtension, subdirectory: "Wallpapers")
        // SwiftPM development builds run outside the packaged application bundle.
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/BentoKit/Wallpapers")
            .appendingPathComponent(rawValue).appendingPathExtension(fileExtension)
        guard let url = bundled ?? (FileManager.default.fileExists(atPath: source.path) ? source : nil),
              let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1000
              ] as CFDictionary) else { return nil }
        let image = NSImage(cgImage: cgImage, size: .zero)
        Self.thumbnails.setObject(image, forKey: rawValue as NSString)
        return image
    }
}

/// A cropped, downsampled wallpaper behind the live controls.
struct SettingsPreviewBackground: View {
    @AppStorage("settingsPreviewWallpaper") private var wallpaper = SettingsWallpaper.portal

    var body: some View {
        GeometryReader { geometry in
            if let image = wallpaper.thumbnail {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                    .accessibilityHidden(true)
            } else {
                Color(nsColor: .windowBackgroundColor)
            }
        }
    }
}
