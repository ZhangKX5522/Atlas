import Foundation

/// One writer per operation. SQLite serializes concurrent writers; photos and metadata commit together.
final class LibraryDatabase {
    private static let applicationID = 0x41544C53 // "ATLS"
    private static let version = 3
    private let db: SQLiteConnection
    let url: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(url: URL, archive: Bool = false) throws {
        self.url = url
        if !archive {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        db = try SQLiteConnection(url: url, readOnly: archive)
        let application = try db.string("PRAGMA application_id")
        let version = Int(try db.string("PRAGMA user_version") ?? "-1") ?? -1
        let firstObject = try db.string("SELECT name FROM sqlite_master LIMIT 1")
        if version == 0 && !archive && application == "0" && firstObject == nil {
            try createSchema()
        } else {
            guard application == String(Self.applicationID), (1...Self.version).contains(version) else {
                throw LibraryError.message("无法识别资料库，或它由更新版本的 Atlas 创建。原文件将保留。")
            }
            if version < Self.version && !archive { try db.transaction { try createIndices() } }
        }
        if !archive { try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
    }

    private func createSchema() throws {
        try db.transaction {
            try db.execute("CREATE TABLE journeys (id TEXT PRIMARY KEY NOT NULL, document BLOB NOT NULL)")
            try db.execute("""
                CREATE TABLE visits (
                    id TEXT PRIMARY KEY NOT NULL, region_id TEXT NOT NULL, country_id TEXT NOT NULL,
                    arrival REAL NOT NULL, journey_id TEXT REFERENCES journeys(id), document BLOB NOT NULL
                )
                """)
            try db.execute("CREATE TABLE images (hash TEXT PRIMARY KEY NOT NULL, original BLOB NOT NULL)")
            try db.execute("""
                CREATE TABLE visit_images (visit_id TEXT NOT NULL REFERENCES visits(id) ON DELETE CASCADE,
                    hash TEXT NOT NULL REFERENCES images(hash), PRIMARY KEY (visit_id, hash))
                """)
            try db.execute("PRAGMA application_id = \(Self.applicationID)")
            try createIndices()
        }
    }

    private func createIndices() throws {
        try db.execute("CREATE INDEX IF NOT EXISTS visits_by_region_day ON visits(region_id, arrival)")
        try db.execute("CREATE INDEX IF NOT EXISTS visits_by_country ON visits(country_id)")
        try db.execute("CREATE INDEX IF NOT EXISTS visits_by_journey_day ON visits(journey_id, arrival)")
        try db.execute("CREATE INDEX IF NOT EXISTS images_by_hash ON visit_images(hash)")
        // A visit keeps its original journey_id. Additional memberships need their
        // own reverse lookup and foreign keys, without copying any image data.
        try db.execute("""
            CREATE TABLE IF NOT EXISTS additional_journeys (
                visit_id TEXT NOT NULL REFERENCES visits(id) ON DELETE CASCADE,
                journey_id TEXT NOT NULL REFERENCES journeys(id),
                PRIMARY KEY (visit_id, journey_id)
            )
            """)
        try db.execute("CREATE INDEX IF NOT EXISTS additional_by_journey ON additional_journeys(journey_id)")
        try db.execute("PRAGMA user_version = \(Self.version)")
    }

    func journeys() throws -> [Journey] {
        let items: [Journey] = try documents("SELECT id, document FROM journeys")
        return try items.map(RecordValidation.journey).sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    func visits() throws -> [Visit] {
        let items: [Visit] = try documents("SELECT id, document FROM visits")
        return try items.map(RecordValidation.visit).sorted { Visit.chronological($1, $0) }
    }

    private func documents<T: Identifiable & Decodable>(_ sql: String, _ values: [SQLValue] = []) throws -> [T] where T.ID == UUID {
        let query = try db.statement(sql, values)
        var result: [T] = []
        while try query.next() {
            let item = try decoder.decode(T.self, from: query.blob(1))
            guard item.id.uuidString == query.string(0) else { throw LibraryError.message("资料库中的记录标识不一致。") }
            result.append(item)
        }
        return result
    }

    func save(_ input: Journey) throws -> Journey {
        try db.transaction { try saveJourney(input) }
    }

    private func saveJourney(_ input: Journey, allowRetry: Bool = false) throws -> Journey {
        var journey = try RecordValidation.journey(input)
        let previous: [Journey] = try documents("SELECT id, document FROM journeys WHERE id = ?", [.string(journey.id.uuidString)])
        if let original = previous.first {
            if allowRetry, original.createdAt == journey.createdAt,
               original.name == journey.name, original.notes == journey.notes {
                return original
            }
            guard original.updatedAt == journey.updatedAt else { throw conflict }
            journey.createdAt = original.createdAt
        }
        journey.updatedAt = Date()
        try put(journey)
        return journey
    }

    /// A nil baseline describes a new journal. A stale edit must not silently
    /// drop a stop that another writer added while the picker was open.
    func save(_ input: Journey, including selection: Set<UUID>, baseline: Set<UUID>?) throws
        -> (journeys: [Journey], visits: [Visit]) {
        try db.transaction {
            var stops = try visits()
            let members = Set(stops.lazy.filter { $0.journeyIDs.contains(input.id) }.map(\.id))
            let unchanged = selection == members
            if let baseline {
                guard try db.string("SELECT id FROM journeys WHERE id = ?", [.string(input.id.uuidString)]) != nil,
                      baseline == members || unchanged else { throw conflict }
            }
            let journey = try saveJourney(input, allowRetry: unchanged)
            var changes = members.symmetricDifference(selection)
            for index in stops.indices where changes.remove(stops[index].id) != nil {
                if selection.contains(stops[index].id) {
                    stops[index].journeyIDs.insert(journey.id)
                } else {
                    stops[index].journeyIDs.remove(journey.id)
                }
                try updateMembership(&stops[index])
            }
            guard changes.isEmpty else {
                throw LibraryError.message("所选到访已被删除，请重新选择记录。")
            }
            return (try journeys(), stops)
        }
    }

    private func put(_ journey: Journey) throws {
        try db.execute("""
            INSERT INTO journeys(id, document) VALUES(?, ?)
            ON CONFLICT(id) DO UPDATE SET document = excluded.document
            """, [.string(journey.id.uuidString), .blob(try encoder.encode(journey))])
    }

    func save(_ input: Visit, newPhotos: [PreparedPhoto]) throws -> Visit {
        var visit = try RecordValidation.visit(input)
        try db.transaction {
            let previous: [Visit] = try documents("SELECT id, document FROM visits WHERE id = ?", [.string(visit.id.uuidString)])
            if let original = previous.first {
                guard original.updatedAt == visit.updatedAt else { throw conflict }
                visit.createdAt = original.createdAt
            }
            let candidates: [Visit] = try documents(
                "SELECT id, document FROM visits WHERE region_id = ? AND arrival = ? AND id <> ?",
                [.string(visit.regionID), .real(visit.arrival.timeIntervalSince1970), .string(visit.id.uuidString)]
            )
            guard !candidates.contains(where: visit.duplicates) else {
                throw LibraryError.message("已存在内容相同的到访。这次保存未更改资料库。")
            }
            for journeyID in visit.journeyIDs {
                guard try db.string("SELECT id FROM journeys WHERE id = ?", [.string(journeyID.uuidString)]) != nil else {
                    throw LibraryError.message("所属旅行已被移除。请重新选择旅行。")
                }
            }
            for asset in newPhotos where visit.photos.contains(asset.photo) {
                try PhotoAsset.validate(asset.data)
                guard PhotoAsset.digest(asset.data) == asset.photo.id else {
                    throw LibraryError.message("照片内容已变更，请重新选择原图。")
                }
                try storePhoto(asset.photo.id, data: asset.data)
            }
            visit.updatedAt = Date()
            try put(visit)
            try pruneImages()
        }
        return visit
    }

    private var conflict: LibraryError {
        .message("这条记录在编辑过程中已更新。请关闭编辑窗口，重新打开最新版本。")
    }

    private func storePhoto(_ hash: String, data: Data) throws {
        try db.execute("INSERT OR IGNORE INTO images(hash, original) VALUES(?, ?)", [.string(hash), .blob(data)])
    }

    private func put(_ visit: Visit) throws {
        try db.execute("""
            INSERT INTO visits(id, region_id, country_id, arrival, journey_id, document) VALUES(?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET region_id = excluded.region_id, country_id = excluded.country_id,
              arrival = excluded.arrival, journey_id = excluded.journey_id, document = excluded.document
            """, [.string(visit.id.uuidString), .string(visit.regionID), .string(visit.countryID),
                  .real(visit.arrival.timeIntervalSince1970), visit.journeyID.map { .string($0.uuidString) } ?? .null,
                  .blob(try encoder.encode(visit))])
        try indexAdditionalJourneys(visit)
        try db.execute("DELETE FROM visit_images WHERE visit_id = ?", [.string(visit.id.uuidString)])
        for photo in visit.photos {
            try db.execute("INSERT INTO visit_images(visit_id, hash) VALUES(?, ?)", [.string(visit.id.uuidString), .string(photo.id)])
        }
    }

    private func indexAdditionalJourneys(_ visit: Visit) throws {
        try db.execute("DELETE FROM additional_journeys WHERE visit_id = ?", [.string(visit.id.uuidString)])
        for id in visit.additionalJourneyIDs ?? [] {
            try db.execute("INSERT INTO additional_journeys(visit_id, journey_id) VALUES(?, ?)",
                           [.string(visit.id.uuidString), .string(id.uuidString)])
        }
    }

    private func updateMembership(_ visit: inout Visit) throws {
        visit.updatedAt = Date()
        try db.execute("UPDATE visits SET journey_id = ?, document = ? WHERE id = ?",
                       [visit.journeyID.map { .string($0.uuidString) } ?? .null,
                        .blob(try encoder.encode(visit)), .string(visit.id.uuidString)])
        try indexAdditionalJourneys(visit)
    }

    func deleteVisit(_ id: UUID) throws {
        try db.transaction {
            try db.execute("DELETE FROM visits WHERE id = ?", [.string(id.uuidString)])
            try pruneImages()
        }
    }

    private func pruneImages() throws {
        try db.execute("DELETE FROM images WHERE NOT EXISTS (SELECT 1 FROM visit_images WHERE hash = images.hash)")
    }

    func deleteJourney(_ id: UUID) throws {
        try db.transaction {
            let records: [Visit] = try documents("""
                SELECT id, document FROM visits WHERE journey_id = ?
                OR id IN (SELECT visit_id FROM additional_journeys WHERE journey_id = ?)
                """, [.string(id.uuidString), .string(id.uuidString)])
            for var visit in records {
                visit.journeyIDs.remove(id)
                try updateMembership(&visit)
            }
            try db.execute("DELETE FROM journeys WHERE id = ?", [.string(id.uuidString)])
        }
    }

    func imageData(_ id: String) throws -> Data {
        let q = try db.statement("SELECT original FROM images WHERE hash = ?", [.string(id)])
        guard try q.next() else { throw LibraryError.message("找不到记录对应的原图。") }
        return q.blob(0)
    }

    func snapshot(to target: URL) throws {
        guard !sameFile(url, target) else { throw LibraryError.message("请选择当前资料库以外的备份位置。") }
        let fm = FileManager.default
        let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? fm.removeItem(at: staging) }
        let temp = staging.appendingPathComponent("Atlas.tmp")
        do {
            let output = try SQLiteConnection(url: temp)
            try db.copyContents(to: output)
            if try output.string("PRAGMA freelist_count") != "0" { try output.execute("VACUUM") }
            guard try output.string("PRAGMA quick_check") == "ok" else { throw LibraryError.message("备份完整性检查失败。") }
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
        if fm.fileExists(atPath: target.path) { _ = try fm.replaceItemAt(target, withItemAt: temp, options: .usingNewMetadataOnly) }
        else { try fm.moveItem(at: temp, to: target) }
    }

    // The committed slot lives in the same transaction as the visits it precedes.
    // Older libraries already use slot zero. A third slot is only needed if the user
    // explicitly opens the otherwise inactive archive from Finder or Files.
    private static let recoveryFiles = ["Before-Restore.atlasarchive", "Before-Recovery.atlasarchive", "Before-Recovery-2.atlasarchive"]

    static func defaultRecoveryURL(in directory: URL) -> URL {
        directory.appendingPathComponent(recoveryFiles[0])
    }

    private func recoveryFile(_ slot: Int) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(Self.recoveryFiles[slot])
    }

    private func activeRecoverySlot() throws -> Int {
        guard try db.string("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'atlas_local_recovery'") != nil else { return 0 }
        guard let value = try db.string("SELECT slot FROM atlas_local_recovery WHERE id = 1"),
              let slot = Int(value), Self.recoveryFiles.indices.contains(slot) else {
            throw LibraryError.message("本地恢复点索引无效。")
        }
        return slot
    }

    func publishedRecoveryURL() throws -> URL { recoveryFile(try activeRecoverySlot()) }

    private func prepareRecoveryPoint(excluding archive: URL) throws {
        let active = try activeRecoverySlot()
        let exists = FileManager.default.fileExists(atPath: recoveryFile(active).path)
        guard let next = Self.recoveryFiles.indices.first(where: {
            (!exists || $0 != active) && !sameFile(recoveryFile($0), archive)
        }) else { throw LibraryError.message("无法选择独立的恢复点。") }

        // BEGIN IMMEDIATE on the writer excludes other changes. A separate read connection
        // can now snapshot the exact pre-restore state before the writer changes any rows.
        let before = try LibraryDatabase(url: url, archive: true)
        try before.snapshot(to: recoveryFile(next))
        try db.execute("CREATE TABLE IF NOT EXISTS atlas_local_recovery(id INTEGER PRIMARY KEY CHECK(id = 1), slot INTEGER NOT NULL)")
        try db.execute("INSERT OR REPLACE INTO atlas_local_recovery(id, slot) VALUES(1, ?)", [.string(String(next))])
    }

    func restore(from archive: URL, saveRecoveryPoint: Bool = true) throws {
        guard !sameFile(url, archive) else { throw LibraryError.message("所选文件已是当前资料库。") }
        let source = try LibraryDatabase(url: archive, archive: true)
        try source.db.execute("BEGIN")
        defer { try? source.db.execute("ROLLBACK") }
        guard try source.db.string("PRAGMA quick_check") == "ok",
              try source.db.string("PRAGMA foreign_key_check") == nil else {
            throw LibraryError.message("备份文件损坏。")
        }
        let tables = try source.db.statement("SELECT name FROM sqlite_master WHERE type = 'table'")
        var actual = Set<String>()
        while try tables.next() { actual.insert(tables.string(0)) }
        guard Set(["journeys", "visits", "images", "visit_images"]).isSubset(of: actual) else {
            throw LibraryError.message("备份文件缺少数据表。")
        }
        let journeys = try source.journeys()
        let visits = try source.visits()
        let journeyIDs = Set(journeys.map(\.id))
        guard journeyIDs.count == journeys.count, Set(visits.map(\.id)).count == visits.count,
              visits.allSatisfy({ $0.journeyIDs.isSubset(of: journeyIDs) }) else {
            throw LibraryError.message("备份中的记录重复或缺少所属旅行。")
        }
        // Validate each original just once, with a single blob in memory. This read
        // transaction pins the same archive pages for the later copy.
        let imageIDs = Set(visits.lazy.flatMap { $0.photos.lazy.map(\.id) })
        for id in imageIDs {
            try autoreleasepool {
                let data = try source.imageData(id)
                try PhotoAsset.validate(data)
                guard PhotoAsset.digest(data) == id else {
                    throw LibraryError.message("备份中的照片与其校验值不符。")
                }
            }
        }
        try db.transaction {
            if saveRecoveryPoint { try prepareRecoveryPoint(excluding: archive) }
            try db.execute("DELETE FROM visits")
            try db.execute("DELETE FROM journeys")
            try db.execute("DELETE FROM images")
            for journey in journeys { try put(journey) }
            for id in imageIDs {
                try autoreleasepool { try storePhoto(id, data: source.imageData(id)) }
            }
            for visit in visits { try put(visit) }
        }
    }

    private func sameFile(_ a: URL, _ b: URL) -> Bool {
        if a.resolvingSymlinksInPath().standardizedFileURL == b.resolvingSymlinksInPath().standardizedFileURL { return true }
        if let x = try? FileManager.default.attributesOfItem(atPath: a.path),
           let y = try? FileManager.default.attributesOfItem(atPath: b.path) {
            return (x[.systemNumber] as? NSNumber) == (y[.systemNumber] as? NSNumber) &&
                   (x[.systemFileNumber] as? NSNumber) == (y[.systemFileNumber] as? NSNumber)
        }
        return false
    }
}
