import Testing
import Foundation
import SQLite3
@testable import KeepressoCore

private let base = Date(timeIntervalSince1970: 1_800_000_000)

// Above the system's limit, so no real process is ever looked up.
private let serverPid: Int32 = 900_101
private let childPid: Int32 = 900_102

private func ms(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }

/// A temporary `opencode.db` in OpenCode 2's layout, held open in WAL mode as
/// a running server holds it.
private final class Store: @unchecked Sendable {
    let directory: URL
    let database: String
    private var handle: OpaquePointer?

    static let tables = """
        CREATE TABLE project (id TEXT PRIMARY KEY, time_active INTEGER);
        CREATE TABLE credential (id TEXT PRIMARY KEY, time_updated INTEGER);
        CREATE TABLE kv (key TEXT PRIMARY KEY, value TEXT, time_updated INTEGER);
        CREATE TABLE session_v2 (id TEXT PRIMARY KEY, parent_id TEXT,
            time_busy INTEGER, time_idle INTEGER);
        CREATE TABLE session_message (id TEXT PRIMARY KEY, session_id TEXT, type TEXT,
            seq INTEGER, time_created INTEGER, time_updated INTEGER, data TEXT);
        CREATE UNIQUE INDEX session_message_session_seq_idx ON session_message (session_id, seq);
        CREATE TABLE part (id TEXT PRIMARY KEY, message_id TEXT, session_id TEXT,
            time_created INTEGER, time_updated INTEGER, data TEXT);
        """

    init(_ schema: String = Store.tables, journal: String = "WAL") throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("opencode-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = directory.appendingPathComponent("opencode.db").path
        #expect(sqlite3_open(database, &handle) == SQLITE_OK)
        run("PRAGMA journal_mode = \(journal);" + schema)
    }

    deinit {
        sqlite3_close(handle)
        try? FileManager.default.removeItem(at: directory)
    }

    func run(_ script: String) {
        #expect(sqlite3_exec(handle, script, nil, nil, nil) == SQLITE_OK, "\(script)")
    }

    /// The file times a write at `date` leaves.
    func touch(_ date: Date) {
        for path in [database, database + "-wal", database + "-shm"]
        where FileManager.default.fileExists(atPath: path) {
            try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
        }
    }

    /// Close as the last process does, leaving only the database file.
    func close() {
        run("PRAGMA wal_checkpoint(TRUNCATE);")
        sqlite3_close(handle)
        handle = nil
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: database + suffix)
        }
    }

    func session(_ id: String, parent: String? = nil, busy: Date?, idle: Date? = nil) {
        let parentValue: String = parent.map { "'\($0)'" } ?? "NULL"
        let busyValue: String = busy.map { String(ms($0)) } ?? "NULL"
        let idleValue: String = idle.map { String(ms($0)) } ?? "NULL"
        let row = "('\(id)', \(parentValue), \(busyValue), \(idleValue))"
        run("INSERT OR REPLACE INTO session_v2 VALUES \(row);")
    }

    func message(_ session: String, seq: Int, updated: Date) {
        let time = ms(updated)
        let row = "('\(session)-\(seq)', '\(session)', 'assistant', \(seq), \(time), \(time), '{}')"
        run("INSERT OR REPLACE INTO session_message VALUES \(row);")
    }

    func part(_ id: String, updated: Date) {
        let time = ms(updated)
        let row = "('\(id)', 'm', 's', \(time), \(time), '{}')"
        run("INSERT INTO part VALUES \(row);")
    }

    /// What the monitor reads at `now`.
    func activity(now: Date = base, runningSince: Date? = nil) -> Date? {
        PSAgentActivityMonitor.opencodeStoreWrite(
            environment: ["OPENCODE_DATA_DIR": directory.path],
            now: now, runningSince: runningSince)
    }

    func exists(_ suffix: String) -> Bool {
        FileManager.default.fileExists(atPath: database + suffix)
    }
}

// MARK: - Reading the database

@Test func opencodeBusySessionIsAgentWorkWhateverTheFileTimes() throws {
    let store = try Store()
    store.session("a", busy: base.addingTimeInterval(-1200))
    store.touch(base.addingTimeInterval(-1200))
    #expect(store.activity() == base)
}

@Test func opencodeSessionThatFinishedIsNotAgentWork() throws {
    let store = try Store()
    store.session("a", busy: base.addingTimeInterval(-60), idle: base.addingTimeInterval(-1))
    store.session("b", busy: nil)
    store.touch(base)
    #expect(store.activity() == nil)
}

@Test func opencodeSessionBusyAgainAfterAnEarlierTurnIsAgentWork() throws {
    let store = try Store()
    store.session("a", busy: base.addingTimeInterval(-5), idle: base.addingTimeInterval(-600))
    #expect(store.activity() == base)
}

@Test(arguments: [
    "INSERT INTO project VALUES ('p', 1800000000000);",
    "INSERT INTO credential VALUES ('c', 1800000000000);",
])
func opencodeWriteWithNoRunningSessionIsNotAgentWork(write: String) throws {
    let store = try Store()
    store.run(write)
    store.touch(base)
    #expect(store.activity() == nil)
}

@Test func opencodeBusyRowOlderThanTheProcessIsLeftFromACrash() throws {
    let store = try Store()
    store.session("a", busy: base.addingTimeInterval(-600))
    #expect(store.activity(runningSince: base.addingTimeInterval(-300)) == nil)
    #expect(store.activity(runningSince: base.addingTimeInterval(-900)) == base)
    #expect(store.activity(runningSince: nil) == base)
}

@Test func opencodeSilentBusySessionStopsCounting() throws {
    let store = try Store()
    store.session("a", busy: base.addingTimeInterval(-7200))
    store.message("a", seq: 1, updated: base.addingTimeInterval(-3660))
    #expect(store.activity() == nil)
    store.message("a", seq: 2, updated: base.addingTimeInterval(-3540))
    #expect(store.activity() == base)
}

@Test func opencodeMessageUpdatedInPlaceKeepsItsSessionCounting() throws {
    let store = try Store()
    store.session("a", busy: base.addingTimeInterval(-7200))
    for seq in 1...30 {
        store.message("a", seq: seq, updated: base.addingTimeInterval(-4000))
    }
    store.message("a", seq: 11, updated: base.addingTimeInterval(-10))
    #expect(store.activity() == base)
}

@Test func opencodeAnotherSessionsMessagesDoNotKeepASilentOneCounting() throws {
    let store = try Store()
    store.session("a", busy: base.addingTimeInterval(-7200))
    store.session("b", busy: base.addingTimeInterval(-60), idle: base)
    store.message("b", seq: 1, updated: base)
    #expect(store.activity() == nil)
}

// MARK: - OpenCode 1.x in the same database

@Test func opencodeOneFreshPartIsAgentWork() throws {
    let store = try Store()
    store.part("prt_1", updated: base.addingTimeInterval(-600))
    store.part("prt_2", updated: base.addingTimeInterval(-5))
    #expect(store.activity() == base.addingTimeInterval(-5))
}

@Test func opencodeOneOldPartIsNotAgentWork() throws {
    let store = try Store()
    store.part("prt_1", updated: base.addingTimeInterval(-21))
    store.touch(base)
    #expect(store.activity() == nil)
}

@Test func opencodeTwoWithoutTheOldPartTableStillReadsItsSessions() throws {
    let store = try Store(Store.tables + "DROP TABLE part;")
    store.touch(base)
    #expect(store.activity() == nil)
    store.session("a", busy: base)
    #expect(store.activity() == base)
}

// MARK: - Falling back to file times

@Test(arguments: [
    // Before OpenCode recorded when a session starts.
    "CREATE TABLE session_v2 (id TEXT PRIMARY KEY, time_idle INTEGER);",
    // A running session, but nowhere to look for its messages.
    "CREATE TABLE session_v2 (id TEXT, time_busy INTEGER, time_idle INTEGER);"
        + "INSERT INTO session_v2 VALUES ('a', 1800000000000, NULL);",
])
func opencodeOtherLayoutsAreJudgedByTheirWrites(schema: String) throws {
    let store = try Store(schema, journal: "DELETE")
    let written = base.addingTimeInterval(-7)
    store.touch(written)
    #expect(store.activity() == written)
}

@Test func opencodeBrokenDatabaseIsJudgedByItsWrites() throws {
    let store = try Store()
    store.close()
    try Data("not a database".utf8).write(to: URL(fileURLWithPath: store.database))
    try Data().write(to: URL(fileURLWithPath: store.database + "-shm"))
    store.touch(base)
    #expect(store.activity() == base)
}

@Test func opencodeDatabaseNothingHasOpenIsReadWithoutCreatingFiles() throws {
    let store = try Store()
    store.session("a", busy: base)
    store.close()
    store.touch(base.addingTimeInterval(-7))
    // No `-shm`: the busy row is not trusted, and the write counts as before.
    #expect(store.activity() == base.addingTimeInterval(-7))
    #expect(!store.exists("-shm"))
    #expect(!store.exists("-wal"))
}

@Test func opencodeClosedDatabaseStillHidesItsHousekeeping() throws {
    let store = try Store()
    store.run("INSERT INTO kv VALUES ('mcp/tools/a', '{}', \(ms(base)));")
    store.close()
    store.touch(base)
    #expect(store.activity() == nil)
    #expect(!store.exists("-shm"))
}

// MARK: - Wiring

@Test func opencodeProcessStartDatesItsBusyRows() throws {
    let started = try #require(ClaudeProcessStatus.processStartTime(getpid()))
    let store = try Store()
    func activity() -> Date? {
        PSAgentActivityMonitor.transcriptActivity(
            agent: "opencode", cwd: nil, pid: getpid(),
            environment: ["OPENCODE_DATA_DIR": store.directory.path])
    }
    // Silence is measured by the real clock here, so a message is current.
    store.message("a", seq: 1, updated: Date())
    store.session("a", busy: started.addingTimeInterval(-60))
    #expect(activity() == nil)
    store.session("a", busy: started.addingTimeInterval(1))
    #expect(activity() != nil)
}

// MARK: - Through the monitor and trigger

private final class World: @unchecked Sendable {
    private let lock = NSLock()
    private var _wall = base
    private var _childCPU: Double?

    var wall: Date {
        get { lock.withLock { _wall } }
        set { lock.withLock { _wall = newValue } }
    }
    /// A process under the server, using this much CPU; `nil` for none.
    var childCPU: Double? {
        get { lock.withLock { _childCPU } }
        set { lock.withLock { _childCPU = newValue } }
    }
}

/// The real monitor and trigger over `opencode serve` and a temporary store.
private struct Server {
    let world = World()
    let store: Store
    let monitor: PSAgentActivityMonitor
    let trigger: AgentActivityTrigger

    init(agent: String = "opencode") throws {
        let world = world
        let store = try Store()
        self.store = store
        let started = base.addingTimeInterval(-86_400)
        monitor = PSAgentActivityMonitor(
            now: { world.wall },
            fetch: {
                // The server's own CPU is high: it must not count.
                var lines = ["\(serverPid) 1 40.0 ?? /Users/x/.local/bin/\(agent) serve --service"]
                if let cpu = world.childCPU {
                    lines.append("\(childPid) \(serverPid) \(cpu) ?? npm exec some-mcp-server")
                }
                return lines.joined(separator: "\n")
            },
            evidence: { _, _, _ in
                store.activity(now: world.wall, runningSince: started)
            },
            hookRecords: { _ in [] },
            classifyOrigin: { _ in nil },
            claudeStatus: { _ in nil },
            claudeSessionWrite: { _ in nil })
        trigger = AgentActivityTrigger(
            monitor: monitor, now: { world.wall },
            uptime: { world.wall.timeIntervalSince(base) + 10_000 })
    }

    var working: Bool { trigger.isSatisfied() }
    var signal: AgentSignal? { trigger.sessionStates.first?.signal }

    /// One new `ps` scan, four seconds later.
    func scan(_ times: Int = 1) async throws {
        for _ in 0..<times {
            world.wall += 4
            let before = monitor.current.scan
            let deadline = ContinuousClock.now + .seconds(30)
            while monitor.current.scan == before, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(2))
            }
            trigger.tick()
        }
    }
}

@Test func opencodeReconnectNeverStartsASession() async throws {
    let server = try Server()
    let store = server.store
    store.run("INSERT INTO kv VALUES ('mcp/tools/old', '{}', \(ms(base) - 7_200_000));")
    store.touch(base.addingTimeInterval(-3600))
    try await server.scan(3)
    #expect(!server.working)

    /// One write, then the scan that sees only what was written so far.
    func step(_ write: String, helperCPU: Double? = nil) async throws {
        store.run(write)
        store.touch(server.world.wall)
        server.world.childCPU = helperCPU
        try await server.scan()
        #expect(!server.working, "\(write)")
    }
    try await step("INSERT INTO project VALUES ('p', \(ms(server.world.wall)));")
    try await step("INSERT INTO kv VALUES ('mcp/tools/a', '{}', \(ms(server.world.wall)));",
                   helperCPU: 60)
    try await step("INSERT INTO kv VALUES ('mcp/tools/b', '{}', \(ms(server.world.wall)));")
    try await step("DELETE FROM kv WHERE key = 'mcp/tools/old';")
    try await step("INSERT INTO credential VALUES ('c', \(ms(server.world.wall)));")
}

@Test(arguments: ["opencode", "opencode2"])
func opencodeQuietTurnWorksFromItsFirstScanUntilItEnds(agent: String) async throws {
    let server = try Server(agent: agent)
    server.store.session("a", busy: server.world.wall)
    server.store.touch(server.world.wall.addingTimeInterval(-1200))
    try await server.scan()
    #expect(server.working)
    #expect(server.signal == .file)

    server.world.wall += 1200
    try await server.scan()
    #expect(server.working)

    server.store.session("a", busy: base, idle: server.world.wall)
    server.store.touch(server.world.wall)
    try await server.scan()
    #expect(!server.working)
}

@Test func opencodeBusySubagentUnderAnIdleParentWorks() async throws {
    let server = try Server()
    server.store.session("parent", busy: base.addingTimeInterval(-60), idle: base)
    server.store.session("child", parent: "parent", busy: base)
    try await server.scan()
    #expect(server.working)
}

@Test func opencodeSilentTurnIsLeftToTheCPU() async throws {
    let server = try Server()
    server.store.session("a", busy: base.addingTimeInterval(-3660))
    server.store.message("a", seq: 1, updated: base.addingTimeInterval(-3660))
    server.store.touch(base)
    try await server.scan(5)
    #expect(!server.working)

    server.world.childCPU = 30
    try await server.scan(5)
    #expect(server.working)
    #expect(server.signal == .cpu)
}
