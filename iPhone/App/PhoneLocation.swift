// 这里值得记下吗？真实的行政区轮廓和地名先让人认出这一站。
// 像收到一枚待盖的旅行印章，暖纸、深墨，确认后才写入手记。
// 地图留在提示背后，定位读数只用于本机查找所属区域。
import CoreLocation
import SwiftUI

/// A location fix is used for identification only. The returned place always
/// carries the catalog's representative coordinate, never the GPS reading.
enum PhoneRegionLookup {
    static func place(at location: CLLocation, in catalog: GeoCatalog, now: Date = .now) -> GeoPlace? {
        let accuracy = location.horizontalAccuracy
        let point = GeoPoint(longitude: location.coordinate.longitude, latitude: location.coordinate.latitude)
        guard point.isGeographic, accuracy.isFinite, accuracy >= 0, accuracy <= 10_000,
              (-5...120).contains(now.timeIntervalSince(location.timestamp)),
              let region = catalog.region(at: point),
              region.id != "CHN",
              let polygon = region.polygons.first(where: { $0.contains(point) }),
              inside(polygon, around: point, radius: max(250, accuracy)) else { return nil }
        return catalog.place(for: region)
    }

    // Check every segment, including holes. Short sampled rays can miss narrow
    // inlets and enclaves. A small margin also allows for simplified coastlines.
    private static func inside(_ polygon: GeoPolygon, around point: GeoPoint, radius: Double) -> Bool {
        let north = 110_500.0
        let east = 111_000 * cos(point.latitude * .pi / 180)
        let square = radius * radius
        for ring in polygon.rings {
            guard let last = ring.last else { return false }
            var x = (last.longitude - point.longitude) * east
            var y = (last.latitude - point.latitude) * north
            for vertex in ring {
                let nextX = (vertex.longitude - point.longitude) * east
                let nextY = (vertex.latitude - point.latitude) * north
                let dx = nextX - x, dy = nextY - y
                let lengthSquared = dx * dx + dy * dy
                let fraction = lengthSquared == 0 ? 0 : min(1, max(0, -(x * dx + y * dy) / lengthSquared))
                let nearestX = x + fraction * dx, nearestY = y + fraction * dy
                if nearestX * nearestX + nearestY * nearestY <= square { return false }
                x = nextX
                y = nextY
            }
        }
        return true
    }
}

@MainActor
final class PhoneLocation: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    enum Status: Equatable {
        case idle, checking, needsPermission, denied, restricted, unavailable, uncertain
        case found(GeoPlace)
    }

    private let catalog: GeoCatalog
    private let defaults: UserDefaults
    private let enabledKey = "atlas.discoverRegions"
    private let skippedKey = "atlas.skippedRegions"
    private let makeManager: () -> CLLocationManager?
    private var manager: CLLocationManager?
    private var active = false
    private var updating = false
    @Published private(set) var enabled: Bool
    @Published private(set) var status: Status = .idle
    @Published private var skipped: [String: Date]

    init(catalog: GeoCatalog, defaults: UserDefaults = .standard,
         makeManager: @escaping () -> CLLocationManager? = { CLLocationManager() }) {
        self.catalog = catalog
        self.defaults = defaults
        self.makeManager = makeManager
        enabled = defaults.bool(forKey: enabledKey)
        skipped = defaults.dictionary(forKey: skippedKey) as? [String: Date] ?? [:]
        super.init()
    }

    func setActive(_ isActive: Bool) {
        active = isActive
        if active {
            let now = Date.now
            let valid = skipped.filter { $0.value > now }
            if valid.count != skipped.count {
                skipped = valid
                defaults.set(valid, forKey: skippedKey)
            }
        }
        updateMonitoring()
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        defaults.set(value, forKey: enabledKey)
        if !value {
            skipped.removeAll()
            defaults.removeObject(forKey: skippedKey)
        }
        updateMonitoring(requestPermission: value)
    }

    func retry() {
        stop()
        updateMonitoring(requestPermission: true)
    }

    private func stop() {
        manager?.stopUpdatingLocation()
        updating = false
        status = .idle
    }

    private func updateMonitoring(requestPermission: Bool = false) {
        guard active, enabled else {
            stop()
            return
        }
        if manager == nil {
            guard let service = makeManager() else { status = .unavailable; return }
            service.desiredAccuracy = kCLLocationAccuracyHundredMeters
            service.distanceFilter = 500
            manager = service
            service.delegate = self
        }
        guard let manager else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            guard !updating else { return }
            updating = true
            status = .checking
            manager.startUpdatingLocation()
        case .notDetermined:
            stop()
            status = .needsPermission
            if requestPermission { manager.requestWhenInUseAuthorization() }
        case .restricted:
            stop()
            status = .restricted
        case .denied:
            stop()
            status = .denied
        @unknown default:
            stop()
            status = .unavailable
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        updateMonitoring()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard active, enabled, updating, let reading = locations.last else { return }
        let match = PhoneRegionLookup.place(at: reading, in: catalog)
        let next = match.map(Status.found) ?? .uncertain
        if next != status { status = next }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard active, enabled, updating else { return }
        if (error as? CLError)?.code == .denied {
            stop()
            status = .denied
        } else {
            status = .unavailable
        }
    }

    func locationManagerDidPauseLocationUpdates(_ manager: CLLocationManager) {
        guard active, enabled else { return }
        stop()
        status = .unavailable
    }

    func shouldSuggest(_ place: GeoPlace, visits: [Visit], now: Date = .now) -> Bool {
        guard skipped[place.regionID, default: .distantPast] <= now else { return false }
        return !visits.contains { $0.regionID == place.regionID }
    }

    func skip(_ place: GeoPlace, now: Date = .now) {
        skipped[place.regionID] = now.addingTimeInterval(24 * 60 * 60)
        defaults.set(skipped, forKey: skippedKey)
    }

    func confirm(_ place: GeoPlace, in library: TravelLibrary) throws -> Visit {
        guard enabled, active, status == .found(place) else {
            throw LibraryError.message("当前位置已变化，请重新确认地区。")
        }
        guard !library.visits.contains(where: { $0.regionID == place.regionID }) else {
            throw LibraryError.message("这片地区已有到访记录。")
        }
        let visit = Visit(placeName: place.name, countryID: place.countryID, countryName: place.countryName,
                          regionID: place.regionID, city: place.cityName ?? "", cityID: place.catalogCityID,
                          latitude: place.coordinate.latitude, longitude: place.coordinate.longitude)
        return try library.save(visit)
    }
}

struct PhoneLocationSection: View {
    @ObservedObject var library: TravelLibrary
    var showsHeader = true
    let saved: (GeoPlace) -> Void
    @EnvironmentObject private var location: PhoneLocation
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { location.enabled }, set: location.setEnabled)) {
                Label("自动发现新地区", systemImage: "location")
            }
            .accessibilityIdentifier("location.enabled")
            if location.enabled { details }
        } header: {
            if showsHeader { Text("到访提醒") }
        } footer: {
            Text("仅在使用时离线识别大陆地级行政区或其他国家与地区。确认后只保存地区代表点。")
                .font(.footnote).foregroundStyle(PhoneInk.muted)
        }
        .listRowBackground(PhoneInk.surface)
    }

    @ViewBuilder private var details: some View {
        switch location.status {
        case .idle, .checking:
            Label("正在识别所在地区…", systemImage: "location.circle")
                .foregroundStyle(PhoneInk.muted)
        case .needsPermission:
            Button("允许在使用期间定位", action: location.retry)
        case .denied:
            Text("定位未开启。请在系统设置中打开定位服务，并允许 Atlas 在使用期间访问位置。")
                .foregroundStyle(PhoneInk.muted)
            Button("打开系统设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        case .restricted:
            Text("此设备限制了定位服务。你仍可在地图上手动选择地区。").foregroundStyle(PhoneInk.muted)
        case .unavailable, .uncertain:
            Text(location.status == .uncertain
                 ? "位置精度不足或靠近边界，请在地图上手动确认地区。"
                 : "暂时无法获取位置，请稍后再试。")
                .foregroundStyle(PhoneInk.muted)
            Button("重新定位", action: location.retry)
        case .found(let place):
            if library.visits.contains(where: { $0.regionID == place.regionID }) {
                Label(place.name + " · 已到访", systemImage: "checkmark.circle")
                    .foregroundStyle(PhoneInk.muted)
            } else {
                PhoneLocationSave(place: place, library: library, saved: saved) {
                    Label("记录到访 · " + place.name, systemImage: "plus")
                }
            }
        }
    }
}

private struct PhoneLocationSave<Content: View>: View {
    let place: GeoPlace
    @ObservedObject var library: TravelLibrary
    let saved: (GeoPlace) -> Void
    @ViewBuilder let content: () -> Content
    @EnvironmentObject private var location: PhoneLocation
    @State private var error: String?

    var body: some View {
        Button {
            do {
                _ = try location.confirm(place, in: library)
                saved(place)
            } catch {
                self.error = error.localizedDescription
            }
        } label: { content() }
        .disabled(library.isWorking || location.status != .found(place))
        .accessibilityIdentifier("location.record")
        .alert("未能保存到访", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("完成") {}
        } message: { Text(error ?? "") }
    }
}

struct PhoneLocationPrompt: View {
    let place: GeoPlace
    let region: GeoRegion
    @ObservedObject var library: TravelLibrary
    let saved: (GeoPlace) -> Void
    let skip: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var height: CGFloat = 308

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("发现新地区", systemImage: "location.fill")
                            .font(.caption.weight(.semibold)).tracking(0.8)
                            .foregroundStyle(PhoneInk.accent)
                        Text(place.name).font(.custom("Songti SC", size: 36, relativeTo: .largeTitle))
                            .accessibilityAddTraits(.isHeader).accessibilityIdentifier("location.place")
                        Text([place.subdivision, place.cityName == nil ? place.continent : place.countryName]
                            .compactMap { $0 }.filter { !$0.isEmpty && $0 != place.name }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(PhoneInk.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !typeSize.isAccessibilitySize {
                        RegionImprint(region: region).foregroundStyle(PhoneInk.accent)
                            .frame(width: 86, height: 86)
                    }
                }
                Text("要记下今天的到访吗？")
                    .font(.body).foregroundStyle(PhoneInk.text)
                VStack(spacing: 4) {
                    PhoneLocationSave(place: place, library: library, saved: saved) {
                        Text("记录到访").font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .foregroundStyle(PhoneInk.paper)
                            .background(PhoneInk.accent, in: Capsule())
                    }.buttonStyle(.plain)
                    Button(action: skip) {
                        Text("此地 24 小时内不再提醒").font(.subheadline.monospacedDigit())
                            .foregroundStyle(PhoneInk.muted)
                            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                    }.accessibilityIdentifier("location.skip")
                }
            }
            .padding(.horizontal, 24).padding(.top, 30).padding(.bottom, 10)
            .background {
                GeometryReader { geometry in
                    Color.clear.onChange(of: geometry.size.height, initial: true) { _, new in
                        if new > 0 { height = ceil(new) }
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(PhoneInk.text)
        .presentationDetents([.height(height), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(PhoneInk.paper)
    }
}
