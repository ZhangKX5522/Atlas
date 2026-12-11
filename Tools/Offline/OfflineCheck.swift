import AppKit
import Darwin
import Foundation
import ImageIO

private struct CheckFailure: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

private func require(_ success: Bool, _ message: String) throws {
    guard success else { throw CheckFailure(message: message) }
}

private func verifyIPDenied() throws {
    let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    if fd < 0 {
        let failure = errno
        try require(failure == EPERM, "创建 IPv4 套接字意外失败，errno=\(failure)")
        print("PASS IPv4 socket denied: EPERM (1)")
        return
    }
    defer { Darwin.close(fd) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = UInt16(9).bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let status = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    let result = errno
    try require(status == -1 && result == EPERM, "未证明 IPv4 被禁止。connect=\(status), errno=\(result)")
    print("PASS IPv4 loopback connect denied: EPERM (1)")
}

@main
struct AtlasOfflineCheck {
    @MainActor static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data(("FAIL " + error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    @MainActor private static func run() throws {
        try verifyIPDenied()
        let args = CommandLine.arguments
        guard args.count == 3, let release = Bundle(path: args[1]) else {
            throw CheckFailure(message: "用法：OfflineCheck <Atlas.app> <输出 PNG>")
        }
        let catalog = try GeoCatalog.load(bundle: release)
        guard let shanghai = catalog.search("Shanghai").first(where: { $0.id == "CN-310000" }),
              let tokyo = catalog.search("Tokyo").first(where: { $0.countryID == "JPN" && $0.cityName == "东京" }) else {
            throw CheckFailure(message: "发布版离线目录缺少上海或东京")
        }
        let shanghaiCenter = GeoPoint(longitude: 121.4737, latitude: 31.2304)
        try require(catalog.region(at: shanghaiCenter)?.id == shanghai.regionID, "上海城区没有命中地级边界")
        try require(catalog.region(at: tokyo.coordinate)?.id == tokyo.regionID, "东京没有命中国家边界")
        print("PASS release geography: \(catalog.countries.count) country/region polygons, \(catalog.prefectures.count) mainland units; point hits CN-310000, JPN")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AtlasOffline-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = TravelLibrary(directory: root.appendingPathComponent("origin"))
        let trip = Journey(name: "上海至东京")
        try library.save(trip)
        for (day, place) in [shanghai, tokyo].enumerated() {
            var visit = Visit()
            visit.placeName = place.name
            visit.countryName = place.countryName; visit.countryID = place.countryID
            visit.regionID = place.regionID; visit.city = place.cityName ?? ""; visit.cityID = place.id
            visit.latitude = place.coordinate.latitude; visit.longitude = place.coordinate.longitude
            visit.arrival = TravelDay.today.addingTimeInterval(Double(day) * 86_400)
            visit.journeyID = trip.id
            try library.save(visit)
        }
        let index = JournalIndex(visits: library.visits, journeys: library.journeys, catalog: catalog)
        try require(index.visitedIDs == ["CN-310000", "JPN"] && index.mainlandCities == 1, "存储的地域归属有误")
        guard let route = index.routes.first, route.stops.count == 2 else { throw CheckFailure(message: "未生成双站路线") }
        let drawing = AtlasRouteDrawing(route)
        guard let leg = drawing.legs.first, let progress = drawing.position(at: leg.duration / 2) else {
            throw CheckFailure(message: "路线无法取样")
        }
        try require(leg.points.count > 2 && (0.49...0.51).contains(progress.fraction), "路线中间帧无效")
        print(String(format: "PASS SQLite + route: 2 stops, 1 journey, %d path vertices, %.1f km; midpoint frame sampled", leg.points.count, leg.lengthKilometers))

        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 960, height: 540)
        let canvas = AtlasMapCanvas(frame: frame)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = canvas
        canvas.update(catalog: catalog, visited: index.visitedIDs, routes: index.routes,
                      selection: nil, paper: false, reduced: true, request: AtlasMapRequest(action: .fitVisited))
        let bytes = try canvas.snapshotPNG(scope: .world)
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CheckFailure(message: "无法解码导出的地图") }
        try require(image.width >= 960 && image.height >= 540 && bytes.count > 20_000, "地图没有形成有效图像")
        try bytes.write(to: URL(fileURLWithPath: args[2]), options: .atomic)
        print("PASS native footprint + route PNG: \(image.width) × \(image.height), \(bytes.count) bytes")
        window.orderOut(nil)

        let archive = root.appendingPathComponent("memory.atlasarchive")
        try library.exportArchive(to: archive)
        let restoredFolder = root.appendingPathComponent("restored")
        try TravelLibrary(directory: restoredFolder).restoreArchive(from: archive)
        let reopened = TravelLibrary(directory: restoredFolder)
        try require(reopened.visits == library.visits && reopened.journeys == library.journeys, "恢复并重新打开后的记录不一致")
        print("PASS archive/export/restore/reopen: 2 identical visits, 1 identical journey")
    }
}
