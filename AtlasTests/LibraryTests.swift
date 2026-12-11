import AppKit
import Foundation
import XCTest
@testable import Atlas

final class LibraryTests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("AtlasTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func paris(_ day: Int = 1) -> Visit {
        var visit = Visit()
        visit.placeName = "巴黎"
        visit.city = "巴黎"
        visit.countryID = "FRA"
        visit.countryName = "法国"
        visit.regionID = "FRA"
        visit.latitude = 48.8566
        visit.longitude = 2.3522
        visit.arrival = TravelDay.calendar.date(from: DateComponents(year: 2025, month: 6, day: day, hour: 12))!
        return visit
    }

    @MainActor
    func testInvalidPersistedCoordinateOffersRecoveryBeforeMapIndexing() throws {
        let folder = try temporaryFolder()
        let file = folder.appendingPathComponent("Travel.sqlite")
        let database = try LibraryDatabase(url:file)
        var invalid = try database.save(paris(), newPhotos:[])
        invalid.longitude = 1000
        let connection = try SQLiteConnection(url:file)
        try connection.execute("UPDATE visits SET document = ? WHERE id = ?", [.blob(try JSONEncoder().encode(invalid)), .string(invalid.id.uuidString)])
        let opened = TravelLibrary(directory:folder)
        XCTAssertTrue(opened.visits.isEmpty)
        XCTAssertNotNil(opened.errorMessage)
        XCTAssertTrue(FileManager.default.fileExists(atPath:file.path))
    }

    private func picture() throws -> PreparedPhoto {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                             bytesPerRow: 8, bitsPerPixel: 32))
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try PhotoAsset.validate(data)
        return PreparedPhoto(photo: VisitPhoto(id: PhotoAsset.digest(data), filename: "河岸.png"), data: data)
    }

    @MainActor func testLocalRestartKeepsRepeatedVisitsIndependent() throws {
        let dir = try temporaryFolder(), lib = TravelLibrary(directory: dir)
        var june = paris(), july = paris(2)
        let trip = Journey(name: "夏季")
        try lib.save(trip)
        june.journeyID = trip.id
        july.journeyID = trip.id
        try lib.save(june)
        try lib.save(july)
        XCTAssertEqual(Set(lib.visits.map(\.regionID)), ["FRA"])
        try lib.deleteVisit(june.id)
        let restarted = TravelLibrary(directory: dir)
        XCTAssertEqual(restarted.visits.map(\.id), [july.id])
        XCTAssertEqual(JournalIndex(visits: restarted.visits).visitedIDs, ["FRA"])
        XCTAssertEqual(restarted.journeys.map(\.id), [trip.id])
        try restarted.deleteJourney(trip.id)
        XCTAssertEqual(restarted.visits.count, 1)
        XCTAssertNil(restarted.visits.first?.journeyID)
    }

    @MainActor func testValidationDuplicateAndEditConflict() throws {
        let library = TravelLibrary(directory: try temporaryFolder())
        var first = paris()
        first.tags = [" 城市 ", "城市", "随笔"]
        try library.save(first)
        XCTAssertEqual(library.visits.first?.tags, ["城市", "随笔"])
        var duplicate = first
        duplicate.id = UUID()
        XCTAssertThrowsError(try library.save(duplicate))
        let saved = try XCTUnwrap(library.visits.first)
        var edited = saved
        edited.notes = "落日"
        try library.save(edited)
        XCTAssertThrowsError(try library.save(saved))
        var wrong = paris(4)
        wrong.departure = paris(3).arrival
        XCTAssertThrowsError(try library.save(wrong))
        wrong.departure = nil
        wrong.latitude = 91
        XCTAssertThrowsError(try library.save(wrong))
        XCTAssertEqual(library.visits.count, 1)
    }

    @MainActor func testBatchJournalsShareVisitsAndPhotosAcrossBackupEditsAndDeletion() throws {
        let root = try temporaryFolder()
        let library = TravelLibrary(directory: root.appendingPathComponent("original"))
        let photo = try picture()
        var museum = paris()
        museum.photos = [photo.photo]
        let first = try library.save(museum, newPhotos: [photo])
        let second = try library.save(paris(2))
        let third = try library.save(paris(3))
        let trip = Journey(name: "巴黎三日")
        let collection = Journey(name: "沿河的记忆")
        try library.save(trip, including: [first.id, second.id])
        try library.save(collection, including: [first.id, third.id])
        let saved = library.visits
        try library.save(collection, including: [third.id, first.id])
        XCTAssertEqual(library.visits, saved)
        XCTAssertEqual(library.journeys.count, 2)
        let index = JournalIndex(visits: library.visits, journeys: library.journeys)
        XCTAssertEqual(index.timeline.count, 3)
        XCTAssertEqual(index.photosCount, 1)
        XCTAssertEqual(index.countries.first?.visits.count, 3)
        XCTAssertEqual(index.visitsByJourney[trip.id]?.map(\.id), [first.id, second.id])
        XCTAssertEqual(index.visitsByJourney[collection.id]?.map(\.id), [first.id, third.id])
        XCTAssertEqual(index.routes.count, 2)
        XCTAssertEqual(library.visits.last?.journeyID, trip.id)
        XCTAssertThrowsError(try library.save(first), "Stale visit must not undo newer memberships")

        let archive = root.appendingPathComponent("journeys.atlasarchive")
        try library.exportArchive(to: archive)
        let restored = TravelLibrary(directory: root.appendingPathComponent("restored"))
        try restored.restoreArchive(from: archive)
        XCTAssertEqual(restored.visits, saved)
        XCTAssertEqual(try restored.imageData(for: photo.photo), photo.data)
        var edit = try XCTUnwrap(restored.journeys.first { $0.id == collection.id })
        edit.notes = "从旧记录中选出的两站"
        try restored.save(edit, including: [first.id, second.id])
        XCTAssertEqual(restored.visits.first?.journeyIDs, [])
        XCTAssertEqual(restored.visits.last?.journeyIDs, [trip.id, collection.id])
        try restored.deleteJourney(trip.id)
        let reopened = TravelLibrary(directory: restored.directory)
        XCTAssertEqual(reopened.visits.last?.journeyID, collection.id)
        XCTAssertEqual(reopened.visits.last?.journeyIDs, [collection.id])
        XCTAssertEqual(try reopened.imageData(for: photo.photo), photo.data)
        try reopened.deleteVisit(first.id)
        XCTAssertEqual(reopened.visits.count, 2)

        try library.deleteJourney(collection.id)
        XCTAssertEqual(library.visits.last?.journeyIDs, [trip.id])
        XCTAssertEqual(library.visits.first?.journeyIDs, [])
        XCTAssertEqual(try library.imageData(for: photo.photo), photo.data)
    }

    @MainActor func testBatchSaveRollsBackMissingSelectionsAndProtectsConcurrentInsertions() throws {
        let root = try temporaryFolder()
        let library = TravelLibrary(directory: root)
        let stop = try library.save(paris())
        let journal = Journey(name: "周末")
        XCTAssertThrowsError(try library.save(journal, including: [stop.id, UUID()]))
        XCTAssertTrue(library.journeys.isEmpty)
        let before = TravelLibrary(directory: root)
        XCTAssertTrue(before.journeys.isEmpty)
        XCTAssertEqual(before.visits, [stop])
        try library.save(journal, including: [stop.id])
        let draft = try XCTUnwrap(library.journeys.first)
        let external = TravelLibrary(directory: root)
        var addition = paris(3)
        addition.journeyID = journal.id
        try external.save(addition)
        XCTAssertThrowsError(try library.save(draft, including: [stop.id]))
        let after = TravelLibrary(directory: root)
        XCTAssertEqual(after.visits.map(\.journeyID), [journal.id, journal.id])
        try after.save(draft, including: [])
        XCTAssertEqual(after.visits.map(\.journeyIDs), [[], []])
        XCTAssertEqual(after.journeys.count, 1)
    }

    @MainActor func testBatchEditorSerializesSavesAndRecoversAfterFailure() async throws {
        let folder = try temporaryFolder()
        let library = TravelLibrary(directory: folder)
        let stop = try library.save(paris())
        let draft = Journey(name: "城市漫步")
        // Hold the writer open to make the second tap deterministic on fast machines.
        let writer = try SQLiteConnection(url: folder.appendingPathComponent("Travel.sqlite"))
        try writer.execute("BEGIN IMMEDIATE")
        defer { try? writer.execute("ROLLBACK") }
        let pending = Task { try await library.saveFromEditor(draft, including: [stop.id]) }
        for _ in 0..<50 where !library.isWorking { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(library.isWorking)
        do {
            try await library.saveFromEditor(draft, including: [stop.id])
            XCTFail("A second write started while the first was in flight")
        } catch { XCTAssertTrue(library.isWorking) }
        try writer.execute("ROLLBACK")
        try await pending.value
        XCTAssertFalse(library.isWorking)
        let saved = library.visits
        XCTAssertEqual(saved.first?.journeyIDs, [draft.id])
        try await library.saveFromEditor(draft, including: [stop.id])
        XCTAssertEqual(library.visits, saved)
        let journey = try XCTUnwrap(library.journeys.first)
        do {
            try await library.saveFromEditor(journey, including: [UUID()])
            XCTFail("A stale selection was accepted")
        } catch { XCTAssertFalse(library.isWorking) }
        XCTAssertEqual(library.journeys, [journey])
        XCTAssertEqual(library.visits, saved)
        try await library.saveFromEditor(journey, including: [])
        XCTAssertTrue(library.visits.first?.journeyIDs.isEmpty == true)
        XCTAssertFalse(library.isWorking)
    }

    @MainActor func testVersionTwoArchiveRemainsReadableAndMigratesOnLocalOpen() throws {
        let root = try temporaryFolder()
        let folder = root.appendingPathComponent("old")
        let source = TravelLibrary(directory: folder)
        let trip = Journey(name: "初夏")
        try source.save(trip)
        var stop = paris()
        stop.journeyID = trip.id
        let saved = try source.save(stop)
        let file = folder.appendingPathComponent("Travel.sqlite")
        let db = try SQLiteConnection(url: file)
        try db.execute("DROP TABLE additional_journeys")
        try db.execute("PRAGMA user_version = 2")
        let restored = TravelLibrary(directory: root.appendingPathComponent("restored"))
        try restored.restoreArchive(from: file)
        XCTAssertEqual(restored.visits, [saved])
        XCTAssertEqual(try db.string("PRAGMA user_version"), "2")
        let migrated = TravelLibrary(directory: folder)
        XCTAssertEqual(try db.string("PRAGMA user_version"), "3")
        let collection = Journey(name: "重访巴黎")
        try migrated.save(collection, including: [stop.id])
        XCTAssertEqual(migrated.visits.first?.journeyIDs, [trip.id, collection.id])
    }

    @MainActor func testFullArchivePhotoRoundTripAndDeduplication() throws {
        let dir = try temporaryFolder()
        let origin = TravelLibrary(directory: dir.appendingPathComponent("original"))
        let original = try picture()
        let inputFile = dir.appendingPathComponent("river.png")
        try original.data.write(to: inputFile)
        let asset = try PhotoAsset.prepare(inputFile)
        try Data("source was edited after selection".utf8).write(to: inputFile)
        XCTAssertEqual(asset.data, original.data)
        var a = paris(), b = paris(3)
        a.photos = [asset.photo]
        b.photos = [asset.photo]
        try origin.save(a, newPhotos: [asset])
        try origin.save(b, newPhotos: [asset])
        let db = try SQLiteConnection(url: origin.directory.appendingPathComponent("Travel.sqlite"), readOnly: true)
        XCTAssertEqual(try db.string("SELECT count(*) FROM images"), "1")
        try origin.deleteVisit(a.id)
        XCTAssertEqual(try origin.imageData(for: asset.photo), asset.data)
        let archive = dir.appendingPathComponent("旅行.atlasarchive")
        try origin.exportArchive(to: archive)
        // Replacing an existing backup is supported.
        try origin.exportArchive(to: archive)
        let restored = TravelLibrary(directory: dir.appendingPathComponent("restored"))
        let old = Journey(name: "恢复前的旅行")
        try restored.save(old)
        try restored.restoreArchive(from: archive)
        XCTAssertEqual(restored.visits, origin.visits)
        XCTAssertEqual(try restored.imageData(for: asset.photo), asset.data)
        XCTAssertNotNil(restored.thumbnail(for: asset.photo))
        XCTAssertTrue(FileManager.default.fileExists(atPath: restored.recoveryURL.path))
        try restored.restoreArchive(from: restored.recoveryURL)
        XCTAssertEqual(restored.journeys.first?.id, old.id)
        XCTAssertTrue(restored.visits.isEmpty)
        XCTAssertEqual(try db.string("SELECT count(*) FROM images"), "1")
        try origin.deleteVisit(b.id)
        XCTAssertEqual(try db.string("SELECT count(*) FROM images"), "0")
    }

    @MainActor func testFailedPhotoCheckPreservesUndoAndRecoveryCanBeToggledAfterRelaunch() async throws {
        let root = try temporaryFolder()
        let receiver = root.appendingPathComponent("receiver")
        let library = TravelLibrary(directory: receiver)
        let first = try library.save(paris())
        let source = TravelLibrary(directory: root.appendingPathComponent("source"))
        let original = try picture()
        var next = paris(9)
        next.photos = [original.photo]
        let second = try source.save(next, newPhotos: [original])
        let good = root.appendingPathComponent("B.atlasarchive")
        try await source.transferArchive(at: good, restoring: false)
        try await library.transferArchive(at: good, restoring: true)
        let firstRecovery = library.recoveryURL
        let before = try Data(contentsOf: firstRecovery)
        let bad = root.appendingPathComponent("wrong-photo.atlasarchive")
        try FileManager.default.copyItem(at: good, to: bad)
        // Still a decodable PNG; only the content digest is wrong.
        let altered = original.data + Data([0])
        try PhotoAsset.validate(altered)
        let edit = try SQLiteConnection(url: bad)
        try edit.execute("UPDATE images SET original = ?", [.blob(altered)])
        do {
            try await library.transferArchive(at: bad, restoring: true)
            XCTFail("恢复接受了不匹配的照片哈希")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("校验值"))
        }
        XCTAssertEqual(library.visits, [second])
        XCTAssertEqual(library.recoveryURL, firstRecovery)
        XCTAssertEqual(try Data(contentsOf: firstRecovery), before)
        let restarted = TravelLibrary(directory: receiver)
        try await restarted.transferArchive(at: restarted.recoveryURL, restoring: true)
        XCTAssertEqual(restarted.visits, [first])
        let again = TravelLibrary(directory: receiver)
        try await again.transferArchive(at: again.recoveryURL, restoring: true)
        XCTAssertEqual(again.visits, [second])
        XCTAssertEqual(try again.imageData(for: original.photo), original.data)
    }

    @MainActor func testRolledBackRestoreKeepsPublishedRecoveryAndCurrentRecords() throws {
        let root = try temporaryFolder()
        let library = TravelLibrary(directory: root.appendingPathComponent("library"))
        let first = try library.save(paris())
        let source = TravelLibrary(directory: root.appendingPathComponent("source"))
        let second = try source.save(paris(4))
        let archive = root.appendingPathComponent("B.atlasarchive")
        try source.exportArchive(to: archive)
        try library.restoreArchive(from: archive)
        let published = library.recoveryURL
        let db = try SQLiteConnection(url: library.directory.appendingPathComponent("Travel.sqlite"))
        // Fail after the next recovery snapshot has been created and its slot has been set
        // inside the current transaction. Both live rows and the pointer must roll back.
        try db.execute("CREATE TRIGGER fail_restore BEFORE INSERT ON visits BEGIN SELECT RAISE(ABORT, 'write refused'); END")
        XCTAssertThrowsError(try library.restoreArchive(from: published))
        let reopened = TravelLibrary(directory: library.directory)
        XCTAssertEqual(reopened.visits, [second])
        XCTAssertEqual(reopened.recoveryURL, published)
        XCTAssertEqual(try LibraryDatabase(url: published, archive: true).visits(), [first])
    }

    @MainActor func testDamagedArchiveRollsBackAndUnreadableLibraryCanRecover() throws {
        let dir = try temporaryFolder()
        let encoder = TravelLibrary(directory: dir.appendingPathComponent("original"))
        let photo = try picture()
        var item = paris()
        item.photos = [photo.photo]
        try encoder.save(item, newPhotos: [photo])
        let good = dir.appendingPathComponent("valid.atlasarchive")
        let damaged = dir.appendingPathComponent("damaged.atlasarchive")
        try encoder.exportArchive(to: good)
        try FileManager.default.copyItem(at: good, to: damaged)
        let damage = try SQLiteConnection(url: damaged)
        try damage.execute("UPDATE images SET original = ?", [.blob(Data("broken".utf8))])
        let target = TravelLibrary(directory: dir.appendingPathComponent("target"))
        let memory = paris(5)
        try target.save(memory)
        XCTAssertThrowsError(try target.restoreArchive(from: damaged))
        XCTAssertEqual(TravelLibrary(directory: target.directory).visits.map(\.id), [memory.id])

        let failedDir = dir.appendingPathComponent("corrupt")
        try FileManager.default.createDirectory(at: failedDir, withIntermediateDirectories: true)
        let originalFile = failedDir.appendingPathComponent("Travel.sqlite")
        let corruptData = Data("a truncated SQLite file".utf8)
        try corruptData.write(to: originalFile)
        let failed = TravelLibrary(directory: failedDir)
        XCTAssertNotNil(failed.errorMessage)
        try failed.restoreArchive(from: good)
        XCTAssertNil(failed.errorMessage)
        XCTAssertEqual(try Data(contentsOf: originalFile), corruptData)
        XCTAssertEqual(TravelLibrary(directory: failedDir).visits.map(\.id), [item.id])
    }

    @MainActor func testVersionMigrationAndUnknownVersionRefusal() throws {
        let dir = try temporaryFolder()
        let library = TravelLibrary(directory: dir)
        try library.save(paris())
        let file = dir.appendingPathComponent("Travel.sqlite")
        let db = try SQLiteConnection(url: file)
        try db.execute("DROP INDEX visits_by_region_day")
        try db.execute("PRAGMA user_version = 1")
        let migrated = TravelLibrary(directory: dir)
        XCTAssertEqual(migrated.visits.count, 1)
        XCTAssertEqual(try db.string("PRAGMA user_version"), "3")
        XCTAssertNotNil(try db.string("SELECT name FROM sqlite_master WHERE name = 'visits_by_region_day'"))
        try db.execute("PRAGMA user_version = 99")
        let unsupported = TravelLibrary(directory: dir)
        XCTAssertNotNil(unsupported.errorMessage)
        XCTAssertThrowsError(try unsupported.save(paris(8)))
        XCTAssertEqual(try db.string("SELECT count(*) FROM visits"), "1")
    }

    @MainActor func testConfirmedCityIDPersistsAcrossRefinedCoordinatesAndOlderArchivesDecode() throws {
        let dir = try temporaryFolder()
        let library = TravelLibrary(directory: dir.appendingPathComponent("source"))
        var museum = paris(), tower = paris(2)
        museum.placeName = "卢浮宫"
        museum.latitude = 48.8606; museum.longitude = 2.3376
        museum.cityID = "NE-1159151613"
        tower.placeName = "埃菲尔铁塔"
        tower.latitude = 48.8584; tower.longitude = 2.2945
        tower.cityID = museum.cityID
        try library.save(museum); try library.save(tower)
        let file = dir.appendingPathComponent("city.atlasarchive")
        try library.exportArchive(to: file)
        let restored = TravelLibrary(directory: dir.appendingPathComponent("restored"))
        try restored.restoreArchive(from: file)
        XCTAssertEqual(Set(restored.visits.compactMap(\.cityID)), ["NE-1159151613"])
        XCTAssertEqual(Set(restored.visits.map(\.longitude)).count, 2)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(museum)) as? [String: Any])
        old.removeValue(forKey: "cityID")
        let historical = try JSONDecoder().decode(Visit.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(historical.cityID)
        XCTAssertEqual(try RecordValidation.visit(historical).city, "巴黎")
    }

    @MainActor func testHistoricalBoundaryIDsRoundTripWithoutRemapping() throws {
        let dir = try temporaryFolder()
        let library = TravelLibrary(directory: dir.appendingPathComponent("source"))
        var historical = paris()
        historical.regionID = "retired-FR-1890"
        try library.save(historical)
        var mismatch = paris(8)
        mismatch.regionID = "CN-310000"
        XCTAssertThrowsError(try library.save(mismatch))
        mismatch.regionID = "JPN"
        XCTAssertThrowsError(try library.save(mismatch))
        let file = dir.appendingPathComponent("history.atlasarchive")
        try library.exportArchive(to: file)
        let restored = TravelLibrary(directory: dir.appendingPathComponent("target"))
        try restored.restoreArchive(from: file)
        XCTAssertEqual(restored.visits.first?.regionID, historical.regionID)
    }

    @MainActor func testLargeArchiveUsesIndexedRegionAndLoadsWithoutReadingPhotoBlobs() throws {
        let dir = try temporaryFolder()
        let starter = TravelLibrary(directory: dir)
        let db = try SQLiteConnection(url: starter.directory.appendingPathComponent("Travel.sqlite"))
        let encoder = JSONEncoder()
        let seed = paris()
        try db.transaction {
            for offset in 0..<10_000 {
                var v = seed
                v.id = UUID()
                v.arrival = seed.arrival.addingTimeInterval(Double(offset) * 86_400)
                try db.execute("INSERT INTO visits(id, region_id, country_id, arrival, journey_id, document) VALUES(?, ?, ?, ?, NULL, ?)",
                               [.string(v.id.uuidString), .string(v.regionID), .string(v.countryID), .real(v.arrival.timeIntervalSince1970), .blob(try encoder.encode(v))])
            }
        }
        let query = try db.statement("EXPLAIN QUERY PLAN SELECT id FROM visits WHERE region_id = 'FRA' AND arrival = 0")
        XCTAssertTrue(try query.next())
        XCTAssertTrue(query.string(3).contains("visits_by_region_day"))
        let start = ContinuousClock.now
        let loaded = TravelLibrary(directory: dir)
        let elapsed = ContinuousClock.now - start
        print("Atlas 10,000-record metadata load and sort: " + String(describing: elapsed))
        XCTAssertEqual(loaded.visits.count, 10_000)
        XCTAssertEqual(Set(loaded.visits.map(\.id)).count, 10_000)
    }

    @MainActor func testInterruptedWriteRollsBackOnReopen() throws {
        let dir = try temporaryFolder()
        let library = TravelLibrary(directory: dir)
        let saved = paris()
        try library.save(saved)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        proc.arguments = [dir.appendingPathComponent("Travel.sqlite").path]
        let input = Pipe(), output = Pipe()
        proc.standardInput = input
        proc.standardOutput = output
        try proc.run()
        defer {
            if proc.isRunning { proc.terminate() }
            try? input.fileHandleForWriting.close()
        }
        // The CLI flushes its output at the end of each completed statement.
        // A separate marker file signals that write-lock acquisition and deletion really ran.
        let marker = dir.appendingPathComponent("transaction-open")
        let sql = "BEGIN IMMEDIATE;\nDELETE FROM visits;\n.once " + marker.path + "\nSELECT 'open';\n"
        try input.fileHandleForWriting.write(contentsOf: Data(sql.utf8))
        let until = Date().addingTimeInterval(4)
        while !FileManager.default.fileExists(atPath: marker.path), proc.isRunning, Date() < until { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        guard proc.isRunning else { return XCTFail("子进程提前结束") }
        XCTAssertEqual(kill(proc.processIdentifier, SIGKILL), 0)
        proc.waitUntilExit()
        XCTAssertEqual(TravelLibrary(directory: dir).visits.map(\.id), [saved.id])
    }

    @MainActor func testDatesAreCivilDaysAndSameDayOrderIsStable() throws {
        var a = paris(), b = paris()
        a.createdAt = Date(timeIntervalSince1970: 500)
        b.createdAt = Date(timeIntervalSince1970: 400)
        XCTAssertEqual([a, b].sorted(by: Visit.chronological).map(\.id), [b.id, a.id])
        a.arrival = TravelDay.calendar.startOfDay(for: a.arrival)
        XCTAssertEqual(try RecordValidation.visit(a).arrival, b.arrival)
    }
}
