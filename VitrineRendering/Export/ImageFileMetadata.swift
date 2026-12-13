import Foundation
import ImageIO
import UniformTypeIdentifiers
import VitrineDomain

/// Text a raster file carries beside its pixels: the capture's alternative text and the
/// opt-in editable project. Both travel in one XMP packet; the description also as EXIF.
public nonisolated struct ImageFileMetadata: Equatable, Sendable {
    /// The image description, written as XMP `dc:description` and EXIF `ImageDescription`.
    /// ImageIO keeps a PNG's `Description` inside the XMP; Spotlight reads `kMDItemDescription`.
    public var description: String?
    /// An `EmbeddedProject` link; only PNG files keep it.
    public var projectLink: String?

    public static let none = ImageFileMetadata()

    public init(description: String? = nil, projectLink: String? = nil) {
        self.description = description
        self.projectLink = projectLink
    }

    /// What a file of `config` carries: its alternative text, plus `projectLink` when given.
    public init(_ config: SnapshotConfig, projectLink: String? = nil) {
        self.init(description: config.altText?.text, projectLink: projectLink)
    }

    static let descriptionPath = "dc:description"

    public var isEmpty: Bool { description == nil && projectLink == nil }

    /// The fields a file of type `typeIdentifier` keeps; only PNG keeps a project.
    func kept(by typeIdentifier: String) -> ImageFileMetadata {
        ImageFileMetadata(
            description: description,
            projectLink: typeIdentifier == UTType.png.identifier ? projectLink : nil)
    }

    /// The EXIF fields, passed as destination properties beside the XMP.
    var properties: [CFString: Any] {
        guard let description else { return [:] }
        return [
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFImageDescription: description]
        ]
    }

    /// One XMP packet with every field, or `nil` if ImageIO refuses one.
    func xmp() -> CGImageMetadata? {
        let metadata = CGImageMetadataCreateMutable()
        if let description {
            guard
                CGImageMetadataSetValueWithPath(
                    metadata, nil, Self.descriptionPath as CFString, description as CFString)
            else { return nil }
        }
        if let projectLink {
            guard
                CGImageMetadataRegisterNamespaceForPrefix(
                    metadata, EmbeddedProject.namespace as CFString,
                    EmbeddedProject.prefix as CFString, nil),
                CGImageMetadataSetValueWithPath(
                    metadata, nil, EmbeddedProject.path as CFString, projectLink as CFString)
            else { return nil }
        }
        return metadata
    }
}
