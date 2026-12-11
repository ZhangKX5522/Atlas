// A reminder is a sealed invitation to record a visit. Only the region and
// civil day survive lookup. Coordinates never enter the inbox or notification.
import CoreLocation
import UIKit
import UserNotifications

struct PhoneArrival: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let regionID: String
    let day: Date
    let issued: Date

    init(regionID: String, arrival: Date, now: Date, timeZone: TimeZone = .current) {
        self.id = "atlas.visit." + UUID().uuidString
        self.regionID = regionID
        var local = Calendar(identifier: .gregorian)
        local.timeZone = timeZone
        var components = local.dateComponents([.year, .month, .day], from: arrival)
        components.hour = 12
        day = TravelDay.calendar.date(from: components) ?? TravelDay.normalized(arrival)
        issued = now
    }

    func isCurrent(at now: Date) -> Bool {
        (-5..<86_400).contains(now.timeIntervalSince(issued))
    }
}

@MainActor
protocol ArrivalNotices {
    func allowed(request: Bool) async -> Bool
    func post(_ arrival: PhoneArrival, place: GeoPlace) async throws
    func remove(_ ids: [String])
}

struct SystemArrivalNotices: ArrivalNotices {
    nonisolated static let category = "atlas.visit.arrival"
    nonisolated static let record = "atlas.visit.record"
    nonisolated static let skip = "atlas.visit.skip"

    static func register(delegate: UNUserNotificationCenterDelegate) {
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        center.setNotificationCategories([visitCategory])
    }

    static var visitCategory: UNNotificationCategory {
        let save = UNNotificationAction(identifier: record, title: "记录到访", options: [.authenticationRequired],
                                        icon: .init(systemImageName: "checkmark.circle"))
        let dismiss = UNNotificationAction(identifier: skip, title: "24 小时内不再提醒",
                                           icon: .init(systemImageName: "bell.slash"))
        return UNNotificationCategory(identifier: category, actions: [save, dismiss],
                                      intentIdentifiers: [], options: [.customDismissAction])
    }

    func allowed(request: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        var settings = await center.notificationSettings()
        if request && settings.authorizationStatus == .notDetermined && !Task.isCancelled {
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
            settings = await center.notificationSettings()
        }
        return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }

    static func request(for arrival: PhoneArrival, place: GeoPlace) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "发现新地区 · " + place.name
        content.body = AtlasDates.string(arrival.day) + " · 长按通知即可记录这次到访。"
        content.categoryIdentifier = category
        content.threadIdentifier = "atlas.arrivals"
        content.sound = .default
        return UNNotificationRequest(identifier: arrival.id, content: content, trigger: nil)
    }

    func post(_ arrival: PhoneArrival, place: GeoPlace) async throws {
        try await UNUserNotificationCenter.current().add(Self.request(for: arrival, place: place))
    }

    func remove(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    func reportFailure(id: String) async {
        let content = UNMutableNotificationContent()
        content.title = "这次到访还未保存"
        content.body = "轻点通知核对地区，检查资料库后重试。"
        content.categoryIdentifier = Self.category
        try? await UNUserNotificationCenter.current().add(.init(identifier: id, content: content, trigger: nil))
        if !PhoneLocation.wantsBackground(in: .standard) { remove([id]) }
    }
}

/// Shared by the SwiftUI scene and background launches. A suspended or terminated
/// app may receive a visit or notification response without creating a window.
@MainActor
final class PhoneServices {
    static let shared = PhoneServices()
    private(set) lazy var library = TravelLibrary(directory: directory)
    let testing: Bool
    private var directory: URL?
    private var loading: Task<GeoCatalog, Error>?
    private var ready: PhoneLocation?

    private init() {
        #if DEBUG
        let process = ProcessInfo.processInfo
        testing = process.arguments.contains("--atlas-ui-testing")
            || process.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil
        if let flag = process.arguments.firstIndex(of: "--atlas-ui-testing"), flag + 1 < process.arguments.count,
           let id = UUID(uuidString: process.arguments[flag + 1]) {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("Atlas-test-" + id.uuidString)
        } else if testing {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("Atlas-host-" + UUID().uuidString)
        }
        #else
        testing = false
        #endif
    }

    func service() async throws -> PhoneLocation {
        if let ready { return ready }
        let task = loading ?? Task.detached(priority: .userInitiated) { try GeoCatalog.load() }
        loading = task
        defer { loading = nil }
        let catalog = try await task.value
        if let ready { return ready }
        let result: PhoneLocation
        #if DEBUG
        if testing {
            let domain = "atlas.location.testing"
            let defaults = UserDefaults(suiteName: domain)!
            defaults.removePersistentDomain(forName: domain)
            result = PhoneLocation(catalog: catalog, defaults: defaults, library: library, makeManager: { nil })
        } else {
            result = PhoneLocation(catalog: catalog, library: library)
        }
        #else
        result = PhoneLocation(catalog: catalog, library: library)
        #endif
        ready = result
        return result
    }
}

@MainActor
final class PhoneAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        guard !PhoneServices.shared.testing else { return true }
        SystemArrivalNotices.register(delegate: self)
        if PhoneLocation.wantsBackground(in: .standard) {
            // Core Location queues CLVisit until a manager with a delegate exists.
            Task {
                let service = try? await PhoneServices.shared.service()
                await service?.restoreBackground()
            }
        }
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        guard request.content.categoryIdentifier == SystemArrivalNotices.category else { return }
        let id = request.identifier
        let action = response.actionIdentifier
        await handle(id: id, action: action)
    }

    private func handle(id: String, action: String) async {
        guard PhoneLocation.wantsBackground(in: .standard), !PhoneServices.shared.testing else { return }
        do {
            let service = try await PhoneServices.shared.service()
            try service.respond(id: id, action: action)
        } catch {
            if PhoneLocation.wantsBackground(in: .standard) { await SystemArrivalNotices().reportFailure(id: id) }
        }
    }
}
