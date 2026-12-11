import AppKit
import ImageIO
import UniformTypeIdentifiers

// Build from the Atlas directory using the command documented in Docs/Cartography.md.
@main
struct OverviewBuilder {
    @MainActor static func main() throws {
        let resources = URL(fileURLWithPath: "Atlas/Resources", isDirectory: true)
        let geography = resources.appendingPathComponent("Geography")
        let catalog = try GeoCatalog(metadata: Data(contentsOf: geography.appendingPathComponent("AtlasGazetteer.json")),
                                     geometry: Data(contentsOf: geography.appendingPathComponent("AtlasBoundaries.atlasgeo")))
        let bundle = try resolveBundle(resources)
        defer { try? FileManager.default.removeItem(at: bundle.bundleURL) }
        let plate = MapPlate(catalog: catalog, bundle: bundle)
        guard plate.relief != nil else { throw CocoaError(.fileReadCorruptFile) }
        for paper in [false, true] {
            let url = resources.appendingPathComponent(paper ? "AtlasPaperPlate.png" : "AtlasBluePlate.png")
            guard let img = plate.makeOverview(MapInks(paper: paper)),
                  let dst = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            CGImageDestinationAddImage(dst, img, nil)
            guard CGImageDestinationFinalize(dst) else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    static func resolveBundle(_ resources: URL) throws -> Bundle {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AtlasPlate-" + UUID().uuidString + ".bundle")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: resources.appendingPathComponent("AtlasRelief.png"),
                                         to: dir.appendingPathComponent("AtlasRelief.png"))
        guard let bundle = Bundle(url: dir) else { throw CocoaError(.fileReadUnknown) }
        return bundle
    }
}
