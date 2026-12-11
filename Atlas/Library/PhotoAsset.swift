import CryptoKit
import Foundation
import ImageIO

enum PhotoAsset {
    static let maximumCount = 24
    static let maximumBytes = 40 * 1024 * 1024

    static func prepare(_ url: URL) throws -> PreparedPhoto {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, (info.fileSize ?? Int.max) <= maximumBytes else {
            throw LibraryError.message("请选择不超过 40 MB 的图片文件。")
        }
        // Map our own copy so editing, truncating or ejecting the user's source after
        // selection cannot change the draft. Unlinking leaves the immutable mapping
        // alive until Data is released, without keeping a named temporary photo.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AtlasPhoto-" + UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: directory) }
        let copy = directory.appendingPathComponent("original")
        try fm.copyItem(at: url, to: copy)
        let data = try Data(contentsOf: copy, options: .mappedIfSafe)
        try validate(data)
        let hash = digest(data)
        return PreparedPhoto(photo: VisitPhoto(id: hash, filename: url.lastPathComponent), data: data)
    }

    static func validate(_ data: Data) throws {
        guard !data.isEmpty, data.count <= maximumBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = info[kCGImagePropertyPixelWidth as String] as? Int,
              let height = info[kCGImagePropertyPixelHeight as String] as? Int,
              (1...100_000).contains(width), (1...100_000).contains(height),
              width * height <= 200_000_000, thumbnail(data, maxPixels: 48) != nil else {
            throw LibraryError.message("该图片无法读取，或超过 2 亿像素 / 40 MB 限制。")
        }
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func thumbnail(_ data: Data, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, min(maxPixels, 4096))
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
