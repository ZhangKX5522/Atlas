import Foundation
import SQLite3

private let copySQLiteValue = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

enum SQLValue {
    case string(String)
    case blob(Data)
    case real(Double)
    case null
}

final class SQLiteConnection {
    let handle: OpaquePointer

    init(url: URL, readOnly: Bool = false) throws {
        var pointer: OpaquePointer?
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(url.path, &pointer, flags | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let pointer else {
            let reason = pointer.map { String(cString: sqlite3_errmsg($0)) } ?? "无法打开数据库"
            if let pointer { sqlite3_close(pointer) }
            throw LibraryError.message("打开资料库失败。\n\(reason)")
        }
        handle = pointer
        sqlite3_busy_timeout(handle, 4_000)
        sqlite3_limit(handle, SQLITE_LIMIT_LENGTH, Int32(PhotoAsset.maximumBytes + 1024 * 1024))
        try execute("PRAGMA trusted_schema = OFF")
        try execute("PRAGMA foreign_keys = ON")
        if readOnly { try execute("PRAGMA query_only = ON") }
        else {
            try execute("PRAGMA secure_delete = ON")
            try execute("PRAGMA synchronous = FULL")
            try execute("PRAGMA fullfsync = ON")
        }
    }

    deinit { sqlite3_close(handle) }

    func statement(_ sql: String, _ values: [SQLValue] = []) throws -> SQLiteStatement {
        try SQLiteStatement(connection: self, sql: sql, values: values)
    }

    func execute(_ sql: String, _ values: [SQLValue] = []) throws {
        let query = try statement(sql, values)
        while try query.next() { }
    }

    func string(_ sql: String, _ values: [SQLValue] = []) throws -> String? {
        let query = try statement(sql, values)
        return try query.next() ? query.string(0) : nil
    }

    func transaction<T>(_ work: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try work()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func failure() -> LibraryError {
        .message("资料库操作失败。\n\(String(cString: sqlite3_errmsg(handle)))")
    }

    func copyContents(to destination: SQLiteConnection) throws {
        guard let backup = sqlite3_backup_init(destination.handle, "main", handle, "main") else {
            throw destination.failure()
        }
        var result: Int32 = SQLITE_OK
        var retries = 0
        repeat {
            result = sqlite3_backup_step(backup, 192)
            if result == SQLITE_BUSY || result == SQLITE_LOCKED {
                guard retries < 80 else { break }
                retries += 1
                sqlite3_sleep(50)
            }
        } while result == SQLITE_OK || result == SQLITE_BUSY || result == SQLITE_LOCKED
        let finished = sqlite3_backup_finish(backup)
        guard result == SQLITE_DONE, finished == SQLITE_OK else { throw destination.failure() }
    }
}

final class SQLiteStatement {
    private let connection: SQLiteConnection
    private let handle: OpaquePointer

    init(connection: SQLiteConnection, sql: String, values: [SQLValue]) throws {
        self.connection = connection
        var pointer: OpaquePointer?
        guard sqlite3_prepare_v2(connection.handle, sql, -1, &pointer, nil) == SQLITE_OK, let pointer else {
            throw connection.failure()
        }
        handle = pointer
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let status: Int32
            switch value {
            case let .string(string):
                status = string.withCString { sqlite3_bind_text(pointer, index, $0, Int32(string.utf8.count), copySQLiteValue) }
            case let .blob(data):
                status = data.withUnsafeBytes { sqlite3_bind_blob(pointer, index, $0.baseAddress, Int32($0.count), copySQLiteValue) }
            case let .real(value):
                status = sqlite3_bind_double(pointer, index, value)
            case .null:
                status = sqlite3_bind_null(pointer, index)
            }
            guard status == SQLITE_OK else { throw connection.failure() }
        }
    }

    deinit { sqlite3_finalize(handle) }

    func next() throws -> Bool {
        switch sqlite3_step(handle) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw connection.failure()
        }
    }

    func string(_ index: Int32) -> String {
        guard let ptr = sqlite3_column_text(handle, index) else { return "" }
        return String(decoding: UnsafeBufferPointer(start: ptr, count: Int(sqlite3_column_bytes(handle, index))), as: UTF8.self)
    }

    func blob(_ index: Int32) -> Data {
        guard let ptr = sqlite3_column_blob(handle, index) else { return Data() }
        return Data(bytes: ptr, count: Int(sqlite3_column_bytes(handle, index)))
    }
}
