import Testing
import Foundation
@testable import KeepressoCore

private typealias Record = AgentHooks.HookRecord
private typealias Sample = PSAgentActivityMonitor.ProcessSample

// Pids above the system's limit, so no real process is ever looked up.
private let wrapperPid: Int32 = 900_001
private let claudePid: Int32 = 900_002
private let helperPid: Int32 = 900_003
private let shellPid: Int32 = 900_004
private let commandPid: Int32 = 900_005

private let claudePath = "/Users/x/Library/Application Support/Claude/claude-code/2.1.358/"
    + "claude.app/Contents/MacOS/claude"

/// What `ps` shows for one Claude app session.
private struct Tree {
    var claude = 0.0
    var helper = 0.0
    /// A Bash tool shell, with this much CPU under it; `nil` for none.
    var shell: Double?

    var ps: String {
        var lines = [
            "\(wrapperPid) 1 0.0 ?? /Applications/Claude.app/Contents/Helpers/disclaimer"
                + " --pgroup -- \(claudePath) --output-format stream-json",
            "\(claudePid) \(wrapperPid) \(claude) ?? \(claudePath) --output-format stream-json",
            "\(helperPid) \(claudePid) \(helper) ?? npm exec some-mcp-server",
        ]
        if let shell {
            lines.append(
                "\(shellPid) \(claudePid) 0.0 ?? /bin/zsh -c source /Users/x/.claude/"
                    + "shell-snapshots/snapshot-zsh-abc.sh && eval 'swift build'")
            lines.append("\(commandPid) \(shellPid) \(shell) ?? swift-build")
        }
        return lines.joined(separator: "\n")
    }
}

private final class World: @unchecked Sendable {
    private let lock = NSLock()
    private var _wall = Date(timeIntervalSince1970: 1_800_000_000)
    private var _awake: TimeInterval = 10_000
    private var _tree = Tree()
    private var _records: [Record] = []
    private var _status: ClaudeProcessStatus?
    private var _lastWrite: Date?

    var wall: Date {
        get { lock.withLock { _wall } }
        set { lock.withLock { _wall = newValue } }
    }
    var awake: TimeInterval {
        get { lock.withLock { _awake } }
        set { lock.withLock { _awake = newValue } }
    }
    var tree: Tree {
        get { lock.withLock { _tree } }
        set { lock.withLock { _tree = newValue } }
    }
    var records: [Record] {
        get { lock.withLock { _records } }
        set { lock.withLock { _records = newValue } }
    }
    var status: ClaudeProcessStatus? {
        get { lock.withLock { _status } }
        set { lock.withLock { _status = newValue } }
    }
    var lastWrite: Date? {
        get { lock.withLock { _lastWrite } }
        set { lock.withLock { _lastWrite = newValue } }
    }

    func ago(_ seconds: TimeInterval) -> Date { wall.addingTimeInterval(-seconds) }

    /// A hook record for the Claude process, from another working folder.
    func record(
        _ state: AgentHooks.HookSessionState, detail: String? = nil, age: TimeInterval = 0,
        origin: AgentHooks.HookSessionOrigin = .claudeApp
    ) {
        records = [Record(
            sessionId: "session-1", state: state, detail: detail, cwd: "/somewhere/else",
            origin: origin, agentPid: claudePid, agent: "claude", updatedAt: ago(age))]
    }

    func report(_ state: ClaudeProcessStatus.State, age: TimeInterval = 0) {
        status = ClaudeProcessStatus(state: state, changedAt: ago(age), sessionId: "session-1")
    }
}

/// The real monitor and trigger over a scripted Claude app session.
private struct AppSession {
    let world = World()
    let monitor: PSAgentActivityMonitor
    let trigger: AgentActivityTrigger

    init(origin: AgentHooks.HookSessionOrigin = .claudeApp) {
        let world = world
        monitor = PSAgentActivityMonitor(
            now: { world.wall },
            fetch: { world.tree.ps },
            evidence: { _, _, _ in nil },
            hookRecords: { _ in world.records },
            classifyOrigin: { _ in origin },
            claudeStatus: { _ in world.status },
            claudeSessionWrite: { _ in world.lastWrite })
        trigger = AgentActivityTrigger(
            monitor: monitor, now: { world.wall }, uptime: { world.awake })
    }

    var working: Bool { trigger.isSatisfied() }
    var signal: AgentSignal? { trigger.sessionStates.first?.signal }

    /// One new `ps` scan, four seconds later.
    func scan(_ times: Int = 1) async throws {
        for _ in 0..<times {
            world.wall += 4
            world.awake += 4
            let before = monitor.current.scan
            let deadline = ContinuousClock.now + .seconds(30)
            while monitor.current.scan == before, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(2))
            }
            trigger.tick()
        }
    }
}

// MARK: - The wrapper

@Test(arguments: [
    "/Applications/Claude.app/Contents/Helpers/disclaimer",
    "/Users/x/My Apps/Claude Second.app/Contents/Helpers/disclaimer",
])
func theRealProcessIsTheSessionNotItsDisclaimerWrapper(disclaimer: String) {
    let sessions = PSAgentActivityMonitor.sessions(
        from: [
            Sample(pid: wrapperPid, ppid: 1, pcpu: 1, tty: nil,
                   command: "\(disclaimer) --pgroup -- \(claudePath) --verbose"),
            Sample(pid: claudePid, ppid: wrapperPid, pcpu: 2, tty: nil,
                   command: "\(claudePath) --verbose"),
        ],
        pathOf: { $0 == wrapperPid ? disclaimer : claudePath })
    #expect(sessions.map(\.pid) == [claudePid])
    #expect(sessions.map(\.cpuPercent) == [2])
}

@Test func aCommandThatOnlyMentionsTheDisclaimerIsStillAnAgent() {
    let sessions = PSAgentActivityMonitor.sessions(
        from: [Sample(pid: claudePid, ppid: 1, pcpu: 0, tty: "s001",
                      command: "claude explain Contents/Helpers/disclaimer")],
        pathOf: { _ in "/usr/local/bin/claude" })
    #expect(sessions.map(\.agent) == ["claude"])
}

@Test func onlyBashToolShellsCountAsShellCPU() {
    func shellCPU(_ tree: Tree) -> Double? {
        PSAgentActivityMonitor.sessions(
            from: PSAgentActivityMonitor.parse(tree.ps), pathOf: { _ in nil }
        ).first?.toolShellCPU
    }
    #expect(shellCPU(Tree(claude: 30, helper: 50)) == nil)
    #expect(shellCPU(Tree(claude: 30, helper: 50, shell: 0)) == 0)
    #expect(shellCPU(Tree(claude: 30, helper: 50, shell: 80)) == 80)
}

// MARK: - The status file

private func statusHome(_ contents: String?) throws -> String {
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("claude-home-\(UUID().uuidString)", isDirectory: true)
    let sessions = home.appendingPathComponent(".claude/sessions")
    try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
    if let contents {
        try Data(contents.utf8).write(to: sessions.appendingPathComponent("\(claudePid).json"))
    }
    return home.path
}

private let changed = Date(timeIntervalSince1970: 1_800_000_000)

private func readStatus(_ contents: String?, startedAfter: TimeInterval? = -100) throws
    -> ClaudeProcessStatus?
{
    let home = try statusHome(contents)
    defer { try? FileManager.default.removeItem(atPath: home) }
    return ClaudeProcessStatus.read(pid: claudePid, home: home) { _ in
        startedAfter.map { changed.addingTimeInterval($0) }
    }
}

@Test func theStatusFileIsReadForALiveProcess() throws {
    let status = try readStatus(#"""
        {"pid":900002,"sessionId":"session-1","status":"busy",
         "statusUpdatedAt":1800000000000,"name":"ignored"}
        """#)
    #expect(status == ClaudeProcessStatus(state: .busy, changedAt: changed, sessionId: "session-1"))
}

@Test(arguments: [
    nil,
    "{broken",
    #"{"status":"thinking","statusUpdatedAt":1800000000000}"#,
    #"{"status":"busy"}"#,
    #"{"statusUpdatedAt":1800000000000}"#,
    #"{"status":"busy","statusUpdatedAt":1800000000000,"parkedJobId":"e7506603"}"#,
])
func aStatusFileThatCannotBeTrustedReadsAsNone(contents: String?) throws {
    #expect(try readStatus(contents) == nil)
}

@Test func aStatusLeftForAReusedOrGonePidReadsAsNone() throws {
    let contents = #"{"status":"busy","statusUpdatedAt":1800000000000}"#
    #expect(try readStatus(contents, startedAfter: 30) == nil)
    #expect(try readStatus(contents, startedAfter: nil) == nil)
}

@Test func theKernelKnowsWhenThisProcessStarted() throws {
    let own = try #require(ClaudeProcessStatus.processStartTime(
        ProcessInfo.processInfo.processIdentifier))
    #expect(own <= Date() && own > Date(timeIntervalSinceNow: -86_400))
}

@Test func theLastWriteComesFromTheSessionsOwnTranscriptAndSubagents() throws {
    let manager = FileManager.default
    let home = manager.temporaryDirectory
        .appendingPathComponent("claude-home-\(UUID().uuidString)", isDirectory: true)
    defer { try? manager.removeItem(at: home) }
    let project = home.appendingPathComponent(".claude/projects/-repo")
    let subagents = project.appendingPathComponent("session-1/subagents")
    try manager.createDirectory(at: subagents, withIntermediateDirectories: true)
    func write(_ url: URL, at date: Date) throws {
        try Data("x".utf8).write(to: url)
        try manager.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }
    try write(project.appendingPathComponent("session-1.jsonl"), at: changed)
    try write(project.appendingPathComponent("session-2.jsonl"), at: changed + 900)
    func last(_ id: String) -> Date? {
        PSAgentActivityMonitor.claudeSessionWrite(sessionId: id, home: home.path)
    }
    #expect(last("session-1") == changed)
    try write(subagents.appendingPathComponent("agent-a.jsonl"), at: changed + 60)
    #expect(last("session-1") == changed + 60)
    #expect(last("session-3") == nil)
    #expect(last("../-repo/session-2") == nil)
}

// MARK: - The rules

@Test func aWorkingRecordMatchesTheRealProcessByItsPid() async throws {
    let app = AppSession()
    app.world.record(.working, age: 300)
    try await app.scan()
    #expect(app.monitor.current.sessions.map(\.pid) == [claudePid])
    #expect(app.working)
    #expect(app.signal == .hook)
}

@Test func busyStaysOnThroughALongSilentTurn() async throws {
    let app = AppSession()
    app.world.record(.working, age: 20 * 60)
    app.world.report(.busy, age: 20 * 60)
    try await app.scan(3)
    #expect(app.working)
}

@Test(arguments: [nil, AgentHooks.HookSessionState.idle, .waiting])
func busyCountsWhenTheHookRecordDoesNotSayWorking(recorded: AgentHooks.HookSessionState?)
    async throws
{
    let app = AppSession()
    if let recorded { app.world.record(recorded, age: 30) }
    app.world.report(.busy)
    try await app.scan()
    #expect(app.working)
    #expect(app.signal == .hook)
}

@Test(arguments: [ClaudeProcessStatus.State.idle, .shell])
func idleOverrulesAStuckWorkingRecordOnlyAfterAMinute(state: ClaudeProcessStatus.State)
    async throws
{
    let app = AppSession()
    app.world.record(.working, age: 100)
    // 30 s old after the next scan.
    app.world.report(state, age: 26)
    try await app.scan()
    #expect(app.working)
    // 58 s, then 62 s.
    try await app.scan(7)
    #expect(app.working)
    try await app.scan()
    #expect(!app.working)
}

@Test func aHookEventAfterTheStatusTurnedIdleWins() async throws {
    let app = AppSession()
    app.world.report(.idle, age: 600)
    app.world.record(.working, detail: "running-command", age: 300)
    try await app.scan()
    #expect(app.working)
}

@Test func withoutAUsableStatusTheHooksDecideAsBefore() async throws {
    let app = AppSession()
    app.world.record(.working, age: 600)
    try await app.scan()
    #expect(app.working)
    // No shell: a finished turn ignores its helpers, as before.
    app.world.record(.idle)
    app.world.tree = Tree(claude: 40, helper: 90)
    try await app.scan(5)
    #expect(!app.working)
}

@Test func anIdleSessionsBusyShellStartsWorkOnceConfirmed() async throws {
    let app = AppSession()
    app.world.record(.idle)
    app.world.report(.idle)
    app.world.tree = Tree(shell: 60)
    try await app.scan(2)
    #expect(!app.working)
    try await app.scan()
    #expect(app.working)
    #expect(app.signal == .cpu)
}

@Test func oneShellBurstOrABusyHelperDoesNotStartAnIdleSession() async throws {
    let app = AppSession()
    app.world.record(.idle)
    app.world.tree = Tree(shell: 0.5)
    try await app.scan(2)
    app.world.tree = Tree(shell: 90)
    try await app.scan()
    app.world.tree = Tree(shell: 0.5)
    try await app.scan(6)
    #expect(!app.working)

    app.world.tree = Tree(claude: 30, helper: 90, shell: 0.5)
    try await app.scan(8)
    #expect(!app.working)
}

@Test func aSmallSteadyShellCommandIsStillWork() async throws {
    let app = AppSession()
    app.world.record(.idle)
    app.world.tree = Tree(helper: 90, shell: 8)
    try await app.scan(8)
    #expect(app.working)
    try await app.scan(40)
    #expect(app.working)
}

@Test func aBackgroundCommandKeepsTheSessionOnWhenItsTurnEnds() async throws {
    let app = AppSession()
    app.world.record(.working)
    app.world.report(.busy)
    app.world.tree = Tree(claude: 20, shell: 80)
    try await app.scan(3)
    app.world.record(.idle)
    app.world.report(.idle)
    app.world.tree = Tree(helper: 1, shell: 80)
    for _ in 0..<10 {
        try await app.scan()
        #expect(app.working)
    }
    app.world.tree = Tree(helper: 1)
    try await app.scan()
    #expect(!app.working)
}

@Test func silenceForAnHourWithoutAShellStopsCounting() async throws {
    let app = AppSession()
    app.world.record(.working, age: 61 * 60)
    app.world.report(.busy, age: 61 * 60)
    app.world.lastWrite = app.world.ago(61 * 60)
    try await app.scan(3)
    #expect(!app.working)
    // Unknown, not idle: CPU decides.
    app.world.tree = Tree(claude: 60)
    try await app.scan()
    #expect(app.working)
    #expect(app.signal == .cpu)
}

@Test(arguments: ["shell", "transcript", "status", "record"])
func anySignOfLifeKeepsALongSilentSessionOn(sign: String) async throws {
    let app = AppSession()
    app.world.record(.working, age: sign == "record" ? 60 : 61 * 60)
    app.world.report(.busy, age: sign == "status" ? 60 : 61 * 60)
    app.world.lastWrite = app.world.ago(sign == "transcript" ? 60 : 61 * 60)
    // A quiet long command: its shell is alive and burns nothing.
    if sign == "shell" { app.world.tree = Tree(shell: 0) }
    try await app.scan(3)
    #expect(app.working)
    #expect(app.signal == .hook)
}

@Test func anAgentSilentThroughALongSleepIsResumedUntilItWritesAgain() async throws {
    let app = AppSession()
    app.world.record(.working)
    app.world.report(.busy)
    app.world.lastWrite = app.world.wall
    try await app.scan(3)
    app.trigger.discardObservations()
    app.monitor.invalidate()
    app.world.wall += 2 * 3_600
    try await app.scan()
    #expect(app.working)
    #expect(app.signal == .resumed)
    app.world.lastWrite = app.world.wall
    try await app.scan()
    #expect(app.signal == .hook)
}

@Test func aTerminalSessionReportedIdleStaysIdle() async throws {
    let app = AppSession(origin: .terminal)
    app.world.record(.idle, origin: .terminal)
    app.world.report(.shell)
    app.world.tree = Tree(claude: 30, shell: 90)
    try await app.scan(6)
    #expect(!app.working)
}
