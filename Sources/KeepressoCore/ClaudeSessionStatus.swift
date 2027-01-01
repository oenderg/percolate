import Foundation

/// What Claude Code records about one of its own processes in
/// `~/.claude/sessions/<pid>.json`. The file is internal to Claude Code and
/// undocumented, so anything missing, unreadable or unknown reads as `nil`
/// and hooks and CPU decide as they would without it. Only the fields below
/// are read, and nothing from the file is logged.
public struct ClaudeProcessStatus: Equatable, Sendable {
    public enum State: String, Equatable, Sendable {
        case busy, idle, waiting
        /// Idle with a shell command running.
        case shell
    }

    public var state: State
    /// When ``state`` last changed.
    public var changedAt: Date
    /// The session the process is in, which names its transcript.
    public var sessionId: String?

    public init(state: State, changedAt: Date, sessionId: String? = nil) {
        self.state = state
        self.changedAt = changedAt
        self.sessionId = sessionId
    }

    private struct File: Decodable {
        var status: String?
        var statusUpdatedAt: Double?
        var sessionId: String?
        /// Set on the front end of a session moved to the background, whose
        /// status then stops updating.
        var parkedJobId: String?
    }

    /// A process that started this long after the status changed did not
    /// write it: the pid was reused.
    static let startTolerance: TimeInterval = 1

    public static func read(
        pid: Int32,
        home: String = NSHomeDirectory(),
        processStart: (Int32) -> Date? = processStartTime
    ) -> ClaudeProcessStatus? {
        let url = URL(fileURLWithPath: "\(home)/.claude/sessions/\(pid).json")
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data),
              file.parkedJobId == nil,
              let state = file.status.flatMap(State.init(rawValue:)),
              let milliseconds = file.statusUpdatedAt,
              let started = processStart(pid)
        else { return nil }
        let changedAt = Date(timeIntervalSince1970: milliseconds / 1000)
        guard started.timeIntervalSince(changedAt) <= startTolerance else { return nil }
        return ClaudeProcessStatus(state: state, changedAt: changedAt, sessionId: file.sessionId)
    }

    /// When the kernel says `pid` started, or `nil` once it is gone.
    public static func processStartTime(_ pid: Int32) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970:
            TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
    }
}

extension PSAgentActivityMonitor {
    /// An `idle` status must have lasted this long before it overrules a hook
    /// record still saying `working`.
    static let claudeIdleOverride: TimeInterval = 60
    /// Work claimed by a hook record or `busy` with no sign of life this long,
    /// and no shell command running, is no longer taken on their word.
    static let claudeSilenceLimit: TimeInterval = 60 * 60

    /// Correct one Claude session's hook verdict with the status Claude Code
    /// records for the process. `lastWrite` is asked only when the session has
    /// been silent on every other count.
    static func applyingClaudeStatus(
        _ status: ClaudeProcessStatus?,
        to session: AgentSession,
        lastWrite: (_ sessionId: String) -> Date?,
        now: Date
    ) -> AgentSession {
        var session = session
        let approval = session.hookState == .waiting && session.hookDetail == "waiting-approval"
        let recorded = session.hookUpdatedAt
        switch status?.state {
        case .busy:
            if session.hookState != .working && !approval {
                session.hookState = .working
                session.hookDetail = nil
            }
        case .idle, .shell:
            // A turn stopped by hand sends no `Stop`. A hook event after the
            // status changed, such as a subagent's tool call, outranks it.
            // Records keep whole seconds, hence the second of leeway.
            if let status, session.hookState == .working,
               now.timeIntervalSince(status.changedAt) >= claudeIdleOverride,
               recorded.map({ status.changedAt.timeIntervalSince($0) >= 1 }) ?? true {
                session.hookState = .idle
                session.hookDetail = nil
            }
        case .waiting, nil:
            break
        }

        func silent(since date: Date?) -> Bool {
            date.map { now.timeIntervalSince($0) >= claudeSilenceLimit } ?? true
        }
        if session.hookState == .working, session.toolShellCPU == nil,
           silent(since: recorded), silent(since: status?.changedAt),
           silent(since: (status?.sessionId ?? session.hookSessionId).flatMap(lastWrite)) {
            // Unknown, not idle: CPU and file evidence decide.
            session.hookState = nil
            session.hookDetail = nil
        }

        // A finished turn in the Claude app leaves its helpers running (MCP
        // servers, `git`), so only its own shell commands count, as CPU that
        // has to be confirmed.
        if session.origin == .claudeApp, session.hookState == .idle,
           let shellCPU = session.toolShellCPU {
            session.hookState = nil
            session.hookDetail = nil
            session.hasFreshEvidence = false
            session.cpuPercent = shellCPU
            session.countsOnlyToolShells = true
        }
        return session
    }

    /// The last write to this session's own transcript or its subagents'.
    public static func claudeSessionWrite(
        sessionId: String, home: String = NSHomeDirectory()
    ) -> Date? {
        guard !sessionId.isEmpty,
              sessionId.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        else { return nil }
        let projects = "\(home)/.claude/projects"
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: projects) else { return nil }
        var newest: Date?
        for name in names {
            let base = "\(projects)/\(name)/\(sessionId)"
            let transcript = (try? manager.attributesOfItem(atPath: "\(base).jsonl"))?[.modificationDate]
            for written in [transcript as? Date, newestModification(in: "\(base)/subagents")] {
                guard let written else { continue }
                if newest.map({ written > $0 }) ?? true { newest = written }
            }
        }
        return newest
    }
}
