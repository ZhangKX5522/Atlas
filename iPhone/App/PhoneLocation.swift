// 这里值得记下吗？真实的行政区轮廓和地名先让人认出这一站。
// 像收到一枚待盖的旅行印章，暖纸、深墨，确认后才写入手记。
// 地图留在提示背后，定位读数只用于本机查找所属区域。
import CoreLocation
import SwiftUI
import UserNotifications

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

    let catalog: GeoCatalog
    private let library: TravelLibrary?
    private let notices: any ArrivalNotices
    private let refreshAvailable: () -> Bool
    private var monitoringVisits = false
    // Visit registrations survive the process that started them.
    private var inheritedRegistration: Bool
    private var noticesAllowed: Bool?
    private var authorizationGeneration = 0
    private var permissionTask: Task<Void, Never>?
    private var wantsUpgrade = false
    @Published private(set) var backgroundEnabled: Bool
    @Published private(set) var backgroundState: BackgroundState = .off
    @Published var reviewing: PhoneArrival?
    private var inbox: [PhoneArrival] {
        didSet {
            if inbox.isEmpty { defaults.removeObject(forKey: "atlas.arrivalInbox") }
            else if let data = try? JSONEncoder().encode(inbox) { defaults.set(data, forKey: "atlas.arrivalInbox") }
        }
    }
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
         library: TravelLibrary? = nil, notices: any ArrivalNotices = SystemArrivalNotices(),
         refreshAvailable: @escaping () -> Bool = { UIApplication.shared.backgroundRefreshStatus == .available },
         makeManager: @escaping () -> CLLocationManager? = { CLLocationManager() }) {
        self.library = library
        self.notices = notices
        self.refreshAvailable = refreshAvailable
        backgroundEnabled = Self.wantsBackground(in: defaults)
        inheritedRegistration = Self.wantsBackground(in: defaults)
        inbox = defaults.data(forKey: "atlas.arrivalInbox").flatMap { try? JSONDecoder().decode([PhoneArrival].self, from: $0) } ?? []
        self.catalog = catalog
        self.defaults = defaults
        self.makeManager = makeManager
        enabled = defaults.bool(forKey: enabledKey)
        skipped = defaults.dictionary(forKey: skippedKey) as? [String: Date] ?? [:]
        super.init()
    }

    enum BackgroundState: Equatable {
        case off, preparing, needsAlways, needsNotifications, refreshUnavailable, listening, failed
    }

    static func wantsBackground(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: "atlas.discoverRegions") && defaults.bool(forKey: "atlas.backgroundArrivals")
    }

    func setBackground(_ value: Bool) {
        setBackground(value, at: .now)
    }

    func setBackground(_ value: Bool, at now: Date) {
        guard backgroundEnabled != value, !value || (active && enabled && manager != nil) else { return }
        backgroundEnabled = value
        defaults.set(value, forKey: "atlas.backgroundArrivals")
        if value {
            defaults.set(now, forKey: "atlas.arrivalsSince")
            noticesAllowed = nil
            backgroundState = .preparing
            requestBackgroundPermissions()
        } else {
            authorizationGeneration += 1
            permissionTask?.cancel()
            permissionTask = nil
            wantsUpgrade = false
            noticesAllowed = false
            stopVisits()
            backgroundState = .off
            defaults.removeObject(forKey: "atlas.arrivalsSince")
            remove(inbox.map(\.id))
            reviewing = nil
        }
    }

    private func requestBackgroundPermissions() {
        permissionTask?.cancel()
        permissionTask = Task { await checkNotifications(request: true) }
    }

    // Always permission is requested only as a direct consequence of the
    // second switch. Returning from Settings and cold starts never prompt.
    func restoreBackground() async {
        guard enabled, backgroundEnabled, permissionTask == nil else { return }
        await checkNotifications(request: false)
    }

    private func checkNotifications(request: Bool) async {
        guard enabled, backgroundEnabled, !Task.isCancelled else { return }
        authorizationGeneration += 1
        let ticket = authorizationGeneration
        let allowed = await notices.allowed(request: request)
        guard enabled, backgroundEnabled, authorizationGeneration == ticket, !Task.isCancelled else { return }
        if request { permissionTask = nil }
        noticesAllowed = allowed
        wantsUpgrade = request && allowed
        updateMonitoring()
    }

    private func stopVisits() {
        guard monitoringVisits || inheritedRegistration else { return }
        (manager ?? makeManager())?.stopMonitoringVisits()
        inheritedRegistration = false
        monitoringVisits = false
    }

    private func updateVisits(_ manager: CLLocationManager) {
        guard enabled, backgroundEnabled else { stopVisits(); return }
        guard let allowed = noticesAllowed else { backgroundState = .preparing; return }
        guard allowed else { stopVisits(); backgroundState = .needsNotifications; return }
        guard manager.authorizationStatus == .authorizedAlways else {
            stopVisits()
            backgroundState = .needsAlways
            if wantsUpgrade, active, manager.authorizationStatus == .authorizedWhenInUse {
                wantsUpgrade = false
                manager.requestAlwaysAuthorization()
            }
            return
        }
        wantsUpgrade = false
        guard refreshAvailable() else { stopVisits(); backgroundState = .refreshUnavailable; return }
        if !monitoringVisits {
            monitoringVisits = true
            inheritedRegistration = false
            manager.startMonitoringVisits()
        }
        backgroundState = .listening
    }

    func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        guard enabled, backgroundEnabled, !active, visit.arrivalDate != .distantPast else { return }
        let reading = CLLocation(coordinate: visit.coordinate, altitude: 0, horizontalAccuracy: visit.horizontalAccuracy,
                                 verticalAccuracy: -1, timestamp: visit.arrivalDate)
        Task { await acceptVisit(reading) }
    }

    // CLVisit delivery can lag behind the actual arrival. Validate it separately
    // from foreground fixes, preserving the original civil date across midnight.
    func acceptVisit(_ reading: CLLocation, now: Date = .now) async {
        guard enabled, backgroundEnabled, !active, monitoringVisits, manager?.authorizationStatus == .authorizedAlways,
              reading.timestamp >= (defaults.object(forKey: "atlas.arrivalsSince") as? Date ?? .distantPast),
              (-5...43_200).contains(now.timeIntervalSince(reading.timestamp)),
              let library, !library.isWorking, library.errorMessage == nil,
              let place = PhoneRegionLookup.place(at: reading, in: catalog, now: reading.timestamp),
              shouldSuggest(place, visits: library.visits, now: now) else { return }
        prune(at: now)
        guard !inbox.contains(where: { $0.regionID == place.regionID }) else { return }
        let reminder = PhoneArrival(regionID: place.regionID, arrival: reading.timestamp, now: now)
        inbox.append(reminder)
        do {
            try await notices.post(reminder, place: place)
            if !backgroundEnabled || !inbox.contains(reminder) { notices.remove([reminder.id]) }
        } catch {
            remove([reminder.id])
            if backgroundEnabled { backgroundState = .failed }
        }
    }

    func respond(id: String, action: String, now: Date = .now) throws {
        guard enabled, backgroundEnabled else { return }
        prune(at: now)
        guard let arrival = inbox.first(where: { $0.id == id }),
              let region = catalog.regionsByID[arrival.regionID], let library else { return }
        let place = catalog.place(for: region)
        guard shouldSuggest(place, visits: library.visits, now: now) else { remove([id]); return }
        switch action {
        case SystemArrivalNotices.record:
            _ = try saveReminder(arrival, to: library, now: now)
        case SystemArrivalNotices.skip, UNNotificationDismissActionIdentifier:
            skip(place, now: now)
        case UNNotificationDefaultActionIdentifier:
            reviewing = arrival
        default: break
        }
    }

    func saveReminder(_ arrival: PhoneArrival, to library: TravelLibrary, now: Date = .now) throws -> Visit {
        guard enabled, backgroundEnabled, inbox.contains(arrival), arrival.isCurrent(at: now),
              let region = catalog.regionsByID[arrival.regionID] else {
            throw LibraryError.message("这条到访提醒已失效，请在地图上确认地区。")
        }
        return try save(catalog.place(for: region), on: arrival.day, in: library)
    }

    private func prune(at now: Date) {
        remove(inbox.filter { !$0.isCurrent(at: now) }.map(\.id))
        removeRecordedReminders()
    }

    func removeRecordedReminders() {
        guard let library, !inbox.isEmpty else { return }
        let visited = Set(library.visits.map(\.regionID))
        remove(inbox.filter { visited.contains($0.regionID) }.map(\.id))
    }

    private func remove(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        inbox.removeAll { ids.contains($0.id) }
        if let reviewing, ids.contains(reviewing.id) { self.reviewing = nil }
        notices.remove(ids)
    }

    func setActive(_ isActive: Bool) {
        active = isActive
        if active {
            let now = Date.now
            prune(at: now)
            if backgroundEnabled { Task { await restoreBackground() } }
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
            setBackground(false)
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
        if updating { manager?.stopUpdatingLocation() }
        updating = false
        status = .idle
    }

    private func updateMonitoring(requestPermission: Bool = false) {
        guard enabled, active || backgroundEnabled else {
            stop()
            stopVisits()
            // The system permission sheet can make a scene inactive. Keep its
            // delegate alive through that transition, with both services stopped.
            if !enabled {
                manager?.delegate = nil
                manager = nil
            }
            return
        }
        // On a background relaunch, attach the delegate only once the notification
        // permission is known. Core Location may immediately hand over a queued visit.
        if !active, backgroundEnabled, noticesAllowed == nil, manager == nil { return }
        if manager == nil {
            guard let service = makeManager() else { status = .unavailable; return }
            service.desiredAccuracy = kCLLocationAccuracyHundredMeters
            service.distanceFilter = 500
            manager = service
            service.delegate = self
        }
        guard let manager else { return }
        updateVisits(manager)
        guard active else { stop(); return }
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

    func pendingArrival(for place: GeoPlace) -> PhoneArrival? {
        inbox.first { $0.regionID == place.regionID && $0.isCurrent(at: .now) }
    }

    func dismissReview() {
        if let reviewing, let region = catalog.regionsByID[reviewing.regionID] {
            skip(catalog.place(for: region))
        }
        reviewing = nil
    }

    func skip(_ place: GeoPlace, now: Date = .now) {
        skipped[place.regionID] = now.addingTimeInterval(24 * 60 * 60)
        defaults.set(skipped, forKey: skippedKey)
        remove(inbox.filter { $0.regionID == place.regionID }.map(\.id))
    }

    func confirm(_ place: GeoPlace, in library: TravelLibrary) throws -> Visit {
        guard enabled, active, status == .found(place) else {
            throw LibraryError.message("当前位置已变化，请重新确认地区。")
        }
        return try save(place, on: TravelDay.today, in: library)
    }

    private func save(_ place: GeoPlace, on day: Date, in library: TravelLibrary) throws -> Visit {
        guard !library.visits.contains(where: { $0.regionID == place.regionID }) else {
            throw LibraryError.message("这片地区已有到访记录。")
        }
        let visit = Visit(placeName: place.name, countryID: place.countryID, countryName: place.countryName,
                          regionID: place.regionID, city: place.cityName ?? "", cityID: place.catalogCityID,
                          latitude: place.coordinate.latitude, longitude: place.coordinate.longitude, arrival: day)
        let saved = try library.save(visit)
        remove(inbox.filter { $0.regionID == place.regionID }.map(\.id))
        return saved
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
            if location.enabled {
                details
                Toggle(isOn: Binding(get: { location.backgroundEnabled }, set: location.setBackground)) {
                    Label("后台到访提醒", systemImage: "bell.badge")
                }
                .disabled(!canEnableBackground && !location.backgroundEnabled)
                .accessibilityIdentifier("location.background")
                if location.backgroundEnabled { backgroundDetails }
            }
        } header: {
            if showsHeader { Text("到访提醒") }
        } footer: {
            Text(location.enabled
                 ? "后台提醒由系统在停留后触发，可能稍有延迟。关闭后台提醒后，仅在使用时定位。"
                 : "开启后在本机识别新地区，确认后只保存地区代表点。关闭时不获取位置。")
                .font(.footnote).foregroundStyle(PhoneInk.muted)
        }
        .listRowBackground(PhoneInk.surface)
    }

    private var canEnableBackground: Bool {
        switch location.status {
        case .denied, .restricted, .needsPermission, .idle: false
        default: true
        }
    }

    @ViewBuilder private var backgroundDetails: some View {
        switch location.backgroundState {
        case .off: EmptyView()
        case .preparing:
            Label("正在检查权限…", systemImage: "bell").foregroundStyle(PhoneInk.muted)
        case .listening:
            Label("已开启 · 停留在新地区时通知", systemImage: "checkmark.circle")
                .font(.subheadline).foregroundStyle(PhoneInk.accent)
        case .needsAlways:
            permissionHelp("请在系统设置中将定位改为「始终」，以便在未打开 Atlas 时接收到访提醒。")
        case .needsNotifications:
            permissionHelp("请在系统设置中允许 Atlas 发送通知。授权前仅使用前台定位。")
        case .refreshUnavailable:
            permissionHelp("后台刷新暂不可用。请检查低电量模式和系统的「后台 App 刷新」设置。")
        case .failed:
            permissionHelp("未能发送到访提醒，请检查通知设置。")
        }
    }

    private func permissionHelp(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message).font(.subheadline).foregroundStyle(PhoneInk.muted)
            Button("打开系统设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        }.padding(.vertical, 4)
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
                PhoneLocationSave(place: place, library: library, saved: saved, arrival: location.pendingArrival(for: place)) {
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
    var arrival: PhoneArrival? = nil
    @ViewBuilder let content: () -> Content
    @EnvironmentObject private var location: PhoneLocation
    @State private var error: String?

    var body: some View {
        Button {
            do {
                if let arrival { _ = try location.saveReminder(arrival, to: library) }
                else { _ = try location.confirm(place, in: library) }
                saved(place)
            } catch {
                self.error = error.localizedDescription
            }
        } label: { content() }
        .disabled(library.isWorking || (arrival == nil && location.status != .found(place)))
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
    var arrival: PhoneArrival? = nil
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
                Text(arrival.map { "要记下" + AtlasDates.string($0.day) + "的到访吗？" } ?? "要记下今天的到访吗？")
                    .font(.body).foregroundStyle(PhoneInk.text)
                VStack(spacing: 4) {
                    PhoneLocationSave(place: place, library: library, saved: saved, arrival: arrival) {
                        Text("记录到访").font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }.buttonStyle(AtlasAction(prominent: true))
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
