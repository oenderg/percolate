import Foundation
import SQLite3

/// OpenCode 2 records in its database when each session starts and stops
/// running, so its file times need no interpreting. Only times are used, and
/// nothing read from the database is logged.
extension PSAgentActivityMonitor {
    /// A running session with no message written for this long may be waiting
    /// on a question nobody answered, so it no longer counts by itself.
    static let opencodeSilenceLimit: TimeInterval = 60 * 60
    /// How many of a session's newest messages are read for their last write.
    /// Messages are updated in place, so the newest one alone is not enough.
    static let opencodeRecentMessages = 20

    /// What the database itself says about agents at work.
    enum OpenCodeRecord: Equatable {
        /// An older OpenCode, another layout or a database that can't be read:
        /// file times decide.
        case unavailable
        /// When an agent was last known at work, `nil` for none.
        case read(activity: Date?)
    }

    /// `runningSince` is when the OpenCode process asking started: a session
    /// marked running before that was not started by it, and one left behind
    /// by a crash stays marked for good.
    static func opencodeRecord(
        database: String, now: Date, runningSince: Date?
    ) -> OpenCodeRecord {
        // Without `-shm` no process has the database open, and reading it
        // would create one.
        guard FileManager.default.fileExists(atPath: database + "-shm"),
              let handle = openReadOnly(database)
        else { return .unavailable }
        defer { sqlite3_close(handle) }
        do {
            let running = try sqliteRows(
                handle,
                "SELECT id, time_busy FROM session_v2 "
                    + "WHERE time_busy > coalesce(time_idle, -1)"
            ) { statement -> (id: String, since: Date)? in
                guard let id = sqlite3_column_text(statement, 0) else { return nil }
                return (String(cString: id), date(milliseconds: sqlite3_column_int64(statement, 1)))
            }
            for session in running {
                if let runningSince,
                   runningSince.timeIntervalSince(session.since) > ClaudeProcessStatus.startTolerance {
                    continue
                }
                let written = try sqliteDate(
                    handle,
                    "SELECT max(time_updated) FROM (SELECT time_updated FROM session_message "
                        + "WHERE session_id = ?1 ORDER BY seq DESC LIMIT \(opencodeRecentMessages))",
                    binding: session.id)
                let last = max(session.since, written ?? session.since)
                if now.timeIntervalSince(last) < opencodeSilenceLimit {
                    return .read(activity: now)
                }
            }
        } catch {
            return .unavailable
        }
        return .read(activity: opencodeOneWrite(handle, now: now))
    }

    /// OpenCode 1.x shares the database file but marks nothing as running, so
    /// its newest message part counts while it is fresh. OpenCode 2 never
    /// writes that table, and may not have it at all.
    private static func opencodeOneWrite(_ handle: OpaquePointer, now: Date) -> Date? {
        let newest = try? sqliteDate(
            handle, "SELECT time_updated FROM part ORDER BY id DESC LIMIT 1")
        guard let written = newest ?? nil,
              now.timeIntervalSince(written) <= evidenceWindow(for: "opencode")
        else { return nil }
        return written
    }

    /// A read-only connection that creates nothing beside the database: one
    /// that no process has open (no `-shm`) is read as an unchanging file.
    static func openReadOnly(_ database: String) -> OpaquePointer? {
        var path = database
        var flags = SQLITE_OPEN_READONLY
        if !FileManager.default.fileExists(atPath: database + "-shm") {
            path = URL(fileURLWithPath: database).absoluteString + "?immutable=1"
            flags |= SQLITE_OPEN_URI
        }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            return nil
        }
        // The scan must not hang on a lock: a miss only falls back to file times.
        sqlite3_busy_timeout(handle, 50)
        return handle
    }

    private struct SQLiteFailure: Error {}

    private static func sqliteRows<Row>(
        _ handle: OpaquePointer,
        _ query: String,
        binding text: String? = nil,
        row: (OpaquePointer) -> Row?
    ) throws -> [Row] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(handle, query, -1, &statement, nil) == SQLITE_OK,
              let statement
        else { throw SQLiteFailure() }
        if let text {
            let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_text(statement, 1, text, -1, copied) == SQLITE_OK
            else { throw SQLiteFailure() }
        }
        var rows: [Row] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                if let value = row(statement) { rows.append(value) }
            case SQLITE_DONE:
                return rows
            default:
                throw SQLiteFailure()
            }
        }
    }

    /// The milliseconds `query` returns, `nil` for no row or `NULL`.
    private static func sqliteDate(
        _ handle: OpaquePointer, _ query: String, binding text: String? = nil
    ) throws -> Date? {
        try sqliteRows(handle, query, binding: text) { statement -> Date? in
            guard sqlite3_column_type(statement, 0) == SQLITE_INTEGER else { return nil }
            return date(milliseconds: sqlite3_column_int64(statement, 0))
        }.first
    }

    private static func date(milliseconds: Int64) -> Date {
        Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1000)
    }
}
