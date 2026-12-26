//
//  DropletIcon.swift
//  DroppyKit
//
//  The icon contract. Every droplet ships an Icon Composer document; nothing
//  else is accepted.
//

import Foundation

/// The rules a droplet's icon has to satisfy.
///
/// ## Why Icon Composer, and not a PNG
///
/// Droppy draws a droplet's icon at seven sizes, on light and dark chrome,
/// behind glass, and - in the Store's rows - beside a circular creator avatar.
/// A flat PNG can only be right at one of those. An Icon Composer document
/// carries the layers and their per-appearance specializations, so the host
/// composes the correct thing for each surface instead of scaling one bitmap
/// seven ways.
///
/// It is also what stops third-party droplets from looking bolted on: every
/// icon in the Store is an Icon Composer document made in the same style, so
/// a community droplet sits beside Droppy's own without a seam.
///
/// ## Who makes it
///
/// Jordy designs every Store droplet's icon himself, in Icon Composer and in
/// Droppy's current icon style, so it adapts to light, dark, clear and tinted
/// icons and matches the rest of the Store. A droplet's developer does not
/// make one: `droppykit new` writes a placeholder so the harness has
/// something to draw, `droppykit submit` leaves it out of the merge request,
/// and an idea for the icon goes in the merge request's Icon concept section.
/// See <doc:Icons>.
///
/// ## What the document is
///
/// A `.icon` is a **directory**, not a single file:
///
/// ```
/// WorldClock.icon/
///   icon.json          the document: groups, layers, fills, specializations
///   Assets/
///     dial.png         every image icon.json refers to by `image-name`
/// ```
///
/// `icon.json` holds `groups`, each with `layers`, plus optional
/// `fill-specializations` and `supported-platforms`. Layer names are yours;
/// Droppy does not require particular ones. What it requires is that the
/// document is well formed and self-contained, which is what
/// ``DropletIconValidation`` checks.
///
/// ## Geometry
///
/// - Artwork is authored on a 1024×1024 square canvas.
/// - Keep the mark inside the centre 820×820. macOS rounds the corners and
///   the Store clips further; anything outside that box is cut.
/// - Do not draw your own rounded rectangle and do not bake in a shadow. Icon
///   Composer's own `shadow` on the group does that, and a painted-in one
///   shows as a double edge.
///
/// ## What is checked, and what is not
///
/// `Scripts/validate-droplet.sh` refuses an icon document that is not a
/// directory ending in `.icon`, has no readable `icon.json`, declares no
/// layers, or refers to an image that is not in `Assets/`. A package with no
/// icon document passes, because a submission carries none; the Store's
/// publish job is what refuses a droplet without Jordy's icon.
public enum DropletIcon {
    /// Filename extension of an Icon Composer document.
    public static let fileExtension = "icon"

    /// The document inside the `.icon` directory.
    public static let documentFileName = "icon.json"

    /// The directory inside the `.icon` directory holding layer images.
    public static let assetsDirectoryName = "Assets"

    /// Alias of ``fileExtension``, for call sites that read better naming the
    /// document rather than the file.
    public static let documentExtension = fileExtension

    /// Edge length of the icon canvas, in pixels.
    public static let canvasSize: CGFloat = 1024

    /// Edge length of the area artwork must stay inside, in pixels.
    public static let safeAreaSize: CGFloat = 820

    /// Smallest size the Store renders a droplet icon at, in points. Artwork
    /// that becomes a smudge here needs to be simpler, not sharper.
    public static let smallestRenderedSize: CGFloat = 28
}

// MARK: - Validation

/// Why an Icon Composer document was refused.
public enum DropletIconError: Error, Equatable, Sendable, LocalizedError {
    /// Nothing exists at the path the manifest names.
    case missing(String)
    /// The path is not a directory ending in `.icon`.
    case notAnIconDocument(String)
    /// `icon.json` is absent or unreadable.
    case missingDocument
    /// `icon.json` is not valid JSON, or is not shaped like an icon document.
    case malformedDocument(String)
    /// The document declares no layers, so it would render as nothing.
    case noLayers
    /// A layer names an image that is not present in `Assets/`.
    case missingAsset(layer: String, image: String)

    public var errorDescription: String? {
        switch self {
        case .missing(let path):
            return "No icon at \(path)."
        case .notAnIconDocument(let path):
            return "\(path) is not an Icon Composer document. It must be a directory ending in .icon."
        case .missingDocument:
            return "The .icon directory has no icon.json."
        case .malformedDocument(let detail):
            return "icon.json could not be read: \(detail)"
        case .noLayers:
            return "icon.json declares no layers, so the icon would render as nothing."
        case .missingAsset(let layer, let image):
            return "Layer \"\(layer)\" refers to \(image), which is not in the icon's Assets directory."
        }
    }
}

/// Checks an Icon Composer document without rendering it.
///
/// Used by `Scripts/validate-droplet.sh`, by the submission intake, and by the
/// harness's Overview page, so all three refuse the same documents for the
/// same stated reasons.
public enum DropletIconValidation {
    /// Validates the document at `url`.
    ///
    /// - Throws: ``DropletIconError`` describing the first problem found.
    public static func validate(at url: URL) throws {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw DropletIconError.missing(url.lastPathComponent)
        }
        guard isDirectory.boolValue, url.pathExtension == DropletIcon.fileExtension else {
            throw DropletIconError.notAnIconDocument(url.lastPathComponent)
        }

        let documentURL = url.appendingPathComponent(DropletIcon.documentFileName)
        guard let data = try? Data(contentsOf: documentURL) else {
            throw DropletIconError.missingDocument
        }

        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw DropletIconError.malformedDocument(error.localizedDescription)
        }
        guard let root = object as? [String: Any] else {
            throw DropletIconError.malformedDocument("the document is not a JSON object")
        }
        guard let groups = root["groups"] as? [[String: Any]] else {
            throw DropletIconError.malformedDocument("no \"groups\" array")
        }

        let assetsURL = url.appendingPathComponent(DropletIcon.assetsDirectoryName)
        let assets = Set(
            (try? fileManager.contentsOfDirectory(atPath: assetsURL.path)) ?? []
        )

        var layerCount = 0
        for group in groups {
            let layers = group["layers"] as? [[String: Any]] ?? []
            for layer in layers {
                layerCount += 1
                guard let imageName = layer["image-name"] as? String, !imageName.isEmpty else { continue }
                guard assets.contains(imageName) else {
                    throw DropletIconError.missingAsset(
                        layer: layer["name"] as? String ?? "unnamed",
                        image: imageName
                    )
                }
            }
        }

        guard layerCount > 0 else { throw DropletIconError.noLayers }
    }
}

// MARK: - Creator avatar

/// The rules a creator avatar has to satisfy.
///
/// The avatar is the small round mark beside a droplet's name in the Store and
/// on getdroppy.app/droplets. It says who made the thing at a glance, without
/// the user opening anything, and it is what separates the Store's Community
/// shelf from its By Droppy shelf visually rather than only by label.
public enum DropletCreatorAvatar {
    /// Smallest accepted edge length, in pixels. The image must be square.
    public static let minimumPixelSize = 256

    /// Size the Store draws it at, in points.
    public static let renderedSize: CGFloat = 20

    /// Where the avatar lands inside a built `.droplet`.
    ///
    /// `droplet.json` names it relative to the package's `Assets/` directory,
    /// and `build-droplet.sh` copies that directory wholesale into
    /// `Contents/Resources/Assets/`. This is the scaffold's default and the
    /// compatibility fallback for bundles without a readable manifest. A
    /// bundle may name another validated PNG, which the host reads by that
    /// manifest name.
    public static let fileName = "Creator.png"

    /// Default path of the avatar inside a built bundle, relative to the
    /// bundle root. A manifest may name another PNG in the same `Assets/`
    /// directory; use the host renderer to resolve that name.
    public static let bundleRelativePath = "Contents/Resources/Assets/" + fileName

    /// The host clips the avatar to a circle on every surface.
    ///
    /// Ship a square PNG with the artwork centred and **no rounding of your
    /// own**: a pre-rounded image is clipped a second time, and the two radii
    /// disagree by a pixel or two all the way round, which reads as a muddy
    /// edge rather than a circle.
    public static let isClippedToCircleByHost = true

    /// Whether a file at `url` is a plausible avatar.
    ///
    /// Checks the PNG signature and IHDR dimensions. The image must be square
    /// and at least ``minimumPixelSize`` pixels on each edge. Whether the mark
    /// is legible at ``renderedSize`` is a review judgement, not a check.
    public static func validate(at url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path),
              url.pathExtension.lowercased() == "png",
              let data = try? Data(contentsOf: url),
              data.count >= 24,
              [UInt8](data.prefix(8)) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
              [UInt8](data[12..<16]) == [0x49, 0x48, 0x44, 0x52] else {
            throw DropletManifestError.invalidCreatorAvatar(url.lastPathComponent)
        }

        let width = data[16..<20].reduce(UInt32(0)) { partial, byte in
            (partial << 8) | UInt32(byte)
        }
        let height = data[20..<24].reduce(UInt32(0)) { partial, byte in
            (partial << 8) | UInt32(byte)
        }
        guard width == height, width >= UInt32(minimumPixelSize) else {
            throw DropletManifestError.invalidCreatorAvatar(url.lastPathComponent)
        }
    }
}
