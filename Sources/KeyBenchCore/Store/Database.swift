import Foundation
import SQLite3

/// Minimal SQLite wrapper. Deliberately hand-rolled rather than pulling in GRDB:
/// zero third-party dependencies means no embedded frameworks, which keeps the
/// codesigning and notarization step trivial.
public final class Database {
    public enum DBError: Error, CustomStringConvertible {
        case open(String)
        case prepare(String, sql: String)
        case step(String, sql: String)

        public var description: String {
            switch self {
            case .open(let m): return "sqlite open failed: \(m)"
            case .prepare(let m, let sql): return "sqlite prepare failed: \(m)\n  \(sql)"
            case .step(let m, let sql): return "sqlite step failed: \(m)\n  \(sql)"
            }
        }
    }

    /// A value bindable to a statement parameter.
    public enum Value {
        case int(Int64)
        case double(Double)
        case text(String)
        case blob(Data)
        case null

        public init(_ v: Int) { self = .int(Int64(v)) }
        public init(_ v: Int64) { self = .int(v) }
        public init(_ v: Double) { self = .double(v) }
        public init(_ v: String) { self = .text(v) }
        public init(_ v: Bool) { self = .int(v ? 1 : 0) }
        public init(_ v: UInt32) { self = .int(Int64(v)) }
        public init(_ v: UInt64) { self = .int(Int64(bitPattern: v)) }
        public init(_ v: Data) { self = .blob(v) }
        public init(_ v: Date) { self = .double(v.timeIntervalSince1970) }
        public init<T>(_ v: T?, _ wrap: (T) -> Value) { self = v.map(wrap) ?? .null }
    }

    private var handle: OpaquePointer?
    private let queue = DispatchQueue(label: "com.alcybr.KeyBench.db")
    public let path: String

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(path: String) throws {
        self.path = path
        var h: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &h, flags, nil) == SQLITE_OK, let h else {
            let msg = h.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            sqlite3_close_v2(h)
            throw DBError.open(msg)
        }
        handle = h
        // WAL keeps the background monitor's writes from blocking UI reads.
        try execute("PRAGMA journal_mode = WAL")
        try execute("PRAGMA synchronous = NORMAL")
        try execute("PRAGMA foreign_keys = ON")
        try execute("PRAGMA busy_timeout = 5000")
    }

    deinit { sqlite3_close_v2(handle) }

    /// Default location. Application Support rather than the sandbox container, since
    /// the app is not sandboxed (Input Monitoring and IOKit access preclude it).
    public static func defaultPath() throws -> String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KeyBench", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("keybench.sqlite").path
    }

    // MARK: - Execution

    public func execute(_ sql: String) throws {
        try queue.sync {
            var err: UnsafeMutablePointer<CChar>?
            if sqlite3_exec(handle, sql, nil, nil, &err) != SQLITE_OK {
                let msg = err.map { String(cString: $0) } ?? "unknown"
                sqlite3_free(err)
                throw DBError.step(msg, sql: sql)
            }
        }
    }

    @discardableResult
    public func run(_ sql: String, _ params: [Value] = []) throws -> Int64 {
        try queue.sync {
            let stmt = try prepareLocked(sql, params)
            defer { sqlite3_finalize(stmt) }
            let rc = sqlite3_step(stmt)
            guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
                throw DBError.step(String(cString: sqlite3_errmsg(handle)), sql: sql)
            }
            return sqlite3_last_insert_rowid(handle)
        }
    }

    /// Runs `sql` and maps each row with `map`.
    public func query<T>(_ sql: String, _ params: [Value] = [],
                         _ map: (Row) throws -> T) throws -> [T] {
        try queue.sync {
            let stmt = try prepareLocked(sql, params)
            defer { sqlite3_finalize(stmt) }
            var out: [T] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW { out.append(try map(Row(stmt: stmt))) }
                else if rc == SQLITE_DONE { break }
                else { throw DBError.step(String(cString: sqlite3_errmsg(handle)), sql: sql) }
            }
            return out
        }
    }

    public func queryOne<T>(_ sql: String, _ params: [Value] = [],
                            _ map: (Row) throws -> T) throws -> T? {
        try query(sql, params, map).first
    }

    /// Runs `body` inside a transaction, rolling back on any thrown error.
    /// Used for the per-keystroke writes at the end of a test, which would otherwise
    /// be hundreds of individual fsync-bearing commits.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func prepareLocked(_ sql: String, _ params: [Value]) throws -> OpaquePointer? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw DBError.prepare(String(cString: sqlite3_errmsg(handle)), sql: sql)
        }
        for (i, p) in params.enumerated() {
            let idx = Int32(i + 1)
            switch p {
            case .int(let v): sqlite3_bind_int64(stmt, idx, v)
            case .double(let v): sqlite3_bind_double(stmt, idx, v)
            case .text(let v): sqlite3_bind_text(stmt, idx, v, -1, Database.transient)
            case .blob(let d):
                _ = d.withUnsafeBytes { sqlite3_bind_blob(stmt, idx, $0.baseAddress, Int32(d.count), Database.transient) }
            case .null: sqlite3_bind_null(stmt, idx)
            }
        }
        return stmt
    }

    // MARK: - Row

    public struct Row {
        let stmt: OpaquePointer?

        public func int(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
        public func intOpt(_ i: Int32) -> Int64? { isNull(i) ? nil : sqlite3_column_int64(stmt, i) }
        public func double(_ i: Int32) -> Double { sqlite3_column_double(stmt, i) }
        public func doubleOpt(_ i: Int32) -> Double? { isNull(i) ? nil : sqlite3_column_double(stmt, i) }
        public func bool(_ i: Int32) -> Bool { sqlite3_column_int64(stmt, i) != 0 }
        public func date(_ i: Int32) -> Date { Date(timeIntervalSince1970: double(i)) }
        public func uint32(_ i: Int32) -> UInt32 { UInt32(truncatingIfNeeded: int(i)) }
        public func uint64(_ i: Int32) -> UInt64 { UInt64(bitPattern: int(i)) }
        public func isNull(_ i: Int32) -> Bool { sqlite3_column_type(stmt, i) == SQLITE_NULL }

        public func text(_ i: Int32) -> String {
            guard let c = sqlite3_column_text(stmt, i) else { return "" }
            return String(cString: c)
        }
        public func textOpt(_ i: Int32) -> String? { isNull(i) ? nil : text(i) }

        public func data(_ i: Int32) -> Data {
            guard let b = sqlite3_column_blob(stmt, i) else { return Data() }
            return Data(bytes: b, count: Int(sqlite3_column_bytes(stmt, i)))
        }
    }
}
