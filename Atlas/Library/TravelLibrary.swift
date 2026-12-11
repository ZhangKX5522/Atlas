#if canImport(AppKit)
import AppKit
typealias AtlasPlatformImage = NSImage
#else
import UIKit
typealias AtlasPlatformImage = UIImage
#endif
import Combine
import Foundation
import OSLog
import UniformTypeIdentifiers

@MainActor
final class TravelLibrary: ObservableObject {
    @Published private(set) var visits: [Visit] = []
    @Published private(set) var journeys: [Journey] = []
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?
    let directory: URL
    var recoveryURL: URL {
        if let database, let url = try? database.publishedRecoveryURL() { return url }
        return LibraryDatabase.defaultRecoveryURL(in: directory)
    }
    private var database: LibraryDatabase?
    private let thumbnails = NSCache<NSString, AtlasPlatformImage>()
    private let log = Logger(subsystem: "app.atlas.travel", category: "library")

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Atlas", isDirectory: true)
        thumbnails.totalCostLimit = 32 * 1024 * 1024
        do {
            let db = try LibraryDatabase(url: Self.currentURL(in: self.directory))
            let journeys = try db.journeys(), visits = try db.visits()
            self.journeys = journeys
            self.visits = visits
            self.database = db
        } catch {
            errorMessage = "无法载入旅行资料库。\n" + error.localizedDescription
            log.error("资料库载入失败")
        }
    }

    private func availableDatabase() throws -> LibraryDatabase {
        guard !isWorking else { throw LibraryError.message("正在处理资料库文件，请稍后重试。") }
        guard let database else { throw LibraryError.message("旅行资料库无法打开，请检查文件权限或恢复备份。") }
        return database
    }

    @discardableResult
    func save(_ visit: Visit, newPhotos: [PreparedPhoto] = []) throws -> Visit {
        let item = try availableDatabase().save(visit, newPhotos: newPhotos)
        publish(item)
        return item
    }

    func saveFromEditor(_ visit: Visit, newPhotos: [PreparedPhoto]) async throws -> Visit {
        guard !newPhotos.isEmpty else { return try save(visit) }
        let url = try availableDatabase().url
        isWorking = true
        defer { isWorking = false }
        let item = try await Task.detached(priority: .userInitiated) {
            try LibraryDatabase(url: url).save(visit, newPhotos: newPhotos)
        }.value
        publish(item)
        return item
    }

    private func publish(_ item: Visit) {
        var updated = visits.filter { $0.id != item.id }
        let index = updated.firstIndex { Visit.chronological($0, item) } ?? updated.endIndex
        updated.insert(item, at: index)
        visits = updated
    }

    func save(_ journey: Journey) throws {
        let item = try availableDatabase().save(journey)
        var updated = journeys.filter { $0.id != item.id }
        let index = updated.firstIndex { $0.createdAt < item.createdAt } ?? updated.endIndex
        updated.insert(item, at: index)
        journeys = updated
    }

    func save(_ journey: Journey, including visitIDs: Set<UUID>) throws {
        let db = try availableDatabase()
        publish(try db.save(journey, including: visitIDs, baseline: members(of: journey.id)))
    }

    func saveFromEditor(_ journey: Journey, including visitIDs: Set<UUID>) async throws {
        let url = try availableDatabase().url
        let baseline = members(of: journey.id)
        isWorking = true
        defer { isWorking = false }
        let snapshot = try await Task.detached(priority: .userInitiated) {
            try LibraryDatabase(url: url).save(journey, including: visitIDs, baseline: baseline)
        }.value
        publish(snapshot)
    }

    private func members(of id: UUID) -> Set<UUID>? {
        guard journeys.contains(where: { $0.id == id }) else { return nil }
        return Set(visits.lazy.filter { $0.journeyIDs.contains(id) }.map(\.id))
    }

    private func publish(_ snapshot: (journeys: [Journey], visits: [Visit])) {
        journeys = snapshot.journeys
        visits = snapshot.visits
    }

    func deleteVisit(_ id: UUID) throws {
        try availableDatabase().deleteVisit(id)
        visits.removeAll { $0.id == id }
        thumbnails.removeAllObjects()
    }

    func deleteJourney(_ id: UUID) throws {
        let db = try availableDatabase()
        try db.deleteJourney(id)
        try reload(db)
    }

    private func reload(_ db: LibraryDatabase) throws {
        let journeys = try db.journeys(), visits = try db.visits()
        self.journeys = journeys
        self.visits = visits
        thumbnails.removeAllObjects()
    }

    func imageData(for photo: VisitPhoto) throws -> Data {
        guard let database else { throw LibraryError.message("照片资料库无法打开。") }
        return try database.imageData(photo.id)
    }

    func thumbnail(for photo: VisitPhoto, maxPixels: Int = 240) -> AtlasPlatformImage? {
        let key = "\(photo.id)-\(maxPixels)" as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }
        guard let data = try? imageData(for: photo), let cg = PhotoAsset.thumbnail(data, maxPixels: maxPixels) else { return nil }
        #if canImport(AppKit)
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        #else
        let image = UIImage(cgImage: cg)
        #endif
        thumbnails.setObject(image, forKey: key, cost: cg.bytesPerRow * cg.height)
        return image
    }

    func exportArchive(to url: URL) throws {
        try availableDatabase().snapshot(to: url)
    }

    func restoreArchive(from url: URL) throws {
        guard !isWorking else { throw LibraryError.message("资料库正在处理另一项操作。") }
        if let database {
            try database.restore(from: url)
            try reload(database)
        } else {
            let recovered = try Self.recoverUnreadableLibrary(in: directory, from: url)
            let db = try LibraryDatabase(url: recovered)
            try reload(db)
            database = db
        }
        errorMessage = nil
    }

    nonisolated private static func currentURL(in directory: URL) throws -> URL {
        let pointer = directory.appendingPathComponent("CurrentLibrary")
        guard FileManager.default.fileExists(atPath: pointer.path) else { return directory.appendingPathComponent("Travel.sqlite") }
        let name = try String(contentsOf: pointer, encoding: .utf8)
        guard name.hasSuffix(".sqlite"), UUID(uuidString: String(name.dropLast(7))) != nil else {
            throw LibraryError.message("资料库位置索引损坏。可从完整备份恢复。")
        }
        let actual = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: actual.path) else { throw LibraryError.message("资料库文件缺失。可从完整备份恢复。") }
        return actual
    }

    // An unreadable original stays byte-for-byte intact. Switch the pointer only after validation.
    nonisolated private static func recoverUnreadableLibrary(in directory: URL, from archive: URL) throws -> URL {
        let target = directory.appendingPathComponent(UUID().uuidString + ".sqlite")
        do {
            let new = try LibraryDatabase(url: target)
            try new.restore(from: archive, saveRecoveryPoint: false)
            try target.lastPathComponent.write(to: directory.appendingPathComponent("CurrentLibrary"), atomically: true, encoding: .utf8)
            return target
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    #if canImport(AppKit)
    func exportUsingPanel() {
        let panel = NSSavePanel()
        panel.title = "导出完整资料库"
        panel.prompt = "导出"
        panel.allowedContentTypes = [Self.archiveType]
        panel.nameFieldStringValue = "Atlas-\(Date.now.formatted(.iso8601.year().month().day()).prefix(10)).atlasarchive"
        panel.message = "包含全部旅行、到访、标签和照片原件。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        performArchive(url: url, restoring: false)
    }

    func restoreUsingPanel() {
        let panel = NSOpenPanel()
        panel.title = "选择 Atlas 完整备份"
        panel.allowedContentTypes = [Self.archiveType]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "用备份替换当前资料库？"
        alert.informativeText = "「\(url.lastPathComponent)」将替换这里的全部旅行和照片。Atlas 会先在资料库文件夹保留一份恢复前的备份。"
        alert.addButton(withTitle: "取消")
        let confirm = alert.addButton(withTitle: "恢复备份")
        confirm.hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        performArchive(url: url, restoring: true)
    }

    private static var archiveType: UTType {
        UTType(filenameExtension: "atlasarchive") ?? UTType(exportedAs: "app.atlas.travel.archive", conformingTo: .data)
    }

    private func performArchive(url: URL, restoring: Bool) {
        Task {
            do {
                try await transferArchive(at: url, restoring: restoring)
                let alert = NSAlert()
                alert.messageText = restoring ? "资料库已恢复" : "完整备份已导出"
                alert.informativeText = restoring
                    ? "已载入 \(journeys.count) 段旅行和 \(visits.count) 次到访。"
                    : url.lastPathComponent
                alert.addButton(withTitle: "完成")
                alert.addButton(withTitle: "在访达中显示")
                if alert.runModal() == .alertSecondButtonReturn {
                    NSWorkspace.shared.activateFileViewerSelecting([restoring ? self.directory : url])
                }
            } catch {
                errorMessage = error.localizedDescription
                log.error("资料库归档操作失败")
            }
        }
    }
    #endif

    func transferArchive(at url: URL, restoring: Bool) async throws {
        guard !isWorking else { throw LibraryError.message("资料库正在处理另一项操作。") }
        let databaseURL = database?.url
        if !restoring && databaseURL == nil { throw LibraryError.message("资料库无法打开。") }
        let directory = self.directory
        isWorking = true
        defer { isWorking = false }
        let recoveredURL: URL? = try await Task.detached(priority: .userInitiated) {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if let databaseURL {
                let db = try LibraryDatabase(url: databaseURL)
                if restoring { try db.restore(from: url) }
                else { try db.snapshot(to: url) }
                return nil
            }
            return try Self.recoverUnreadableLibrary(in: directory, from: url)
        }.value
        if let recoveredURL { database = try LibraryDatabase(url: recoveredURL) }
        if restoring, let database { try reload(database); errorMessage = nil }
    }
}
