import Foundation

/// Holds back work that only a short CPU burst suggests, where bursts are
/// known to mislead: under a shared server, whose helper processes restart on
/// their own, in an idle Claude app session running a shell command, and for
/// any agent just after a sleep or wake. There, CPU has to
/// last before it may START a session. Hooks and session writes start at once,
/// and stopping is still decided by ``AgentActivityTrigger/step``.
///
/// So that this never costs a real task its keep-awake, two things outlast a
/// discard of the readings:
/// - A recently trusted agent skips confirmation. Only a hook, a session
///   write, confirmed CPU, or an ordinary verdict from CPU that needs no
///   confirmation earns that trust. A verdict this memory or the resume rule
///   allowed never renews it, or restarting helpers would chain forever.
/// - An agent interrupted by the sleep counts as working for a little while
///   after it, so the Mac does not drop off before it can show itself.
struct AgentStartGate {
    /// Confirmed means at least ``confirmationHits`` of the last
    /// ``confirmationScans`` new scans are over the threshold.
    static let confirmationScans = 4
    static let confirmationHits = 3
    /// How far apart the first and last of those hits must be.
    static let confirmationSpan: TimeInterval = 8
    /// The ticker is not exact: three scans four seconds apart can measure a
    /// few milliseconds short of the span.
    static let spanJitter: TimeInterval = 0.5
    /// Every agent needs confirmation this long after the first scan that
    /// follows a sleep or wake.
    static let wakeWindow: TimeInterval = 60
    /// How long trusted work exempts an agent from confirmation, by the wall
    /// clock, so an agent done before bedtime is not exempt all night.
    static let memoryDuration: TimeInterval = 30 * 60
    /// An agent trusted this recently before a discard counts as interrupted.
    static let interruptedRecency: TimeInterval = 60
    /// Awake time an interrupted agent counts as working while it has not
    /// shown itself. Only trusted work refills it, never another sleep.
    static let resumeBudget: TimeInterval = 60

    /// One moment on both clocks. Awake time stands still while the Mac
    /// sleeps.
    struct Instant {
        var wall: Date
        var awake: TimeInterval
    }

    struct Verdict {
        /// The state to carry to the next scan, without the resume rule, so
        /// that rule never feeds the hysteresis of an ordinary verdict.
        var state: AgentActivityTrigger.State
        /// Counts as working only because the sleep interrupted it.
        var resumed: Bool
        /// Whether its end is news: `false` for an agent that is only resumed
        /// after it had already gone idle before the sleep.
        var announces: Bool
    }

    private struct Key: Hashable {
        var pid: Int32
        var agent: String
    }

    /// What outlasts a discard.
    private struct Record {
        var trusted: Instant?
        var interrupted = false
        var wasWorkingWhenInterrupted = false
        /// When the resume budget runs out, in awake time; set on first use.
        var resumeUntil: TimeInterval?
    }

    /// One session's readings since the last discard.
    private struct Track {
        var agent: String
        /// First seen in the wake window and not yet confirmed or released.
        var awaitsConfirmation: Bool
        var readings: [(awake: TimeInterval, over: Bool)] = []
        var threshold: Double?
        /// The running episode began only because of the memory.
        var startedFromMemory = false
        var isWorking = false
        var announces = false

        /// Add a scan's reading and report whether CPU is now confirmed.
        mutating func read(
            _ sample: Double, baseline: Double?, working: Bool, at awake: TimeInterval
        ) -> Bool {
            var limit = min(
                (baseline ?? sample) + AgentActivityTrigger.onDeltaPercent,
                AgentActivityTrigger.hardWorkingFloorPercent)
            // The baseline creeps up under a load that has not started work
            // yet, so a run of hits is held to the level its first one cleared.
            // Once working, that would keep a small steady load on forever.
            if !working, readings.contains(where: \.over), let threshold {
                limit = min(limit, threshold)
            }
            threshold = limit
            readings.append((awake, sample >= limit))
            if readings.count > AgentStartGate.confirmationScans { readings.removeFirst() }
            let hits = readings.filter(\.over)
            guard hits.count >= AgentStartGate.confirmationHits,
                  let first = hits.first, let last = hits.last
            else { return false }
            return last.awake - first.awake
                >= AgentStartGate.confirmationSpan - AgentStartGate.spanJitter
        }
    }

    private var records: [Key: Record] = [:]
    private var tracks: [Int32: Track] = [:]
    private var windowStart: TimeInterval?
    private var windowPending = false
    /// A scan arrived since the last discard. The app discards more than once
    /// around one sleep, and a repeat with nothing seen must change nothing.
    private var observed = false

    /// The readings are about to be thrown away, before a sleep or after a
    /// wake: note who was at work.
    mutating func discard(at instant: Instant) {
        if observed {
            for key in records.keys {
                records[key]?.interrupted = false
                records[key]?.wasWorkingWhenInterrupted = false
            }
            observed = false
        }
        for (pid, track) in tracks where track.isWorking {
            let key = Key(pid: pid, agent: track.agent)
            var record = records[key] ?? Record()
            record.interrupted = true
            record.wasWorkingWhenInterrupted = track.announces
            records[key] = record
        }
        for (key, record) in records {
            if let trusted = record.trusted,
               instant.awake - trusted.awake <= Self.interruptedRecency {
                records[key]?.interrupted = true
            }
        }
        tracks = [:]
        windowStart = nil
        windowPending = true
    }

    /// A real scan arrived. Call before judging its sessions.
    mutating func beginScan(at instant: Instant) {
        observed = true
        if windowPending {
            windowPending = false
            windowStart = instant.awake
            // For an interrupted agent the time asleep does not age the memory.
            for (key, record) in records where record.interrupted {
                guard var trusted = record.trusted else { continue }
                let slept = instant.wall.timeIntervalSince(trusted.wall)
                    - (instant.awake - trusted.awake)
                guard slept > 0 else { continue }
                trusted.wall += slept
                records[key]?.trusted = trusted
            }
        }
        records = records.filter { _, record in
            record.interrupted || record.trusted.map {
                instant.wall.timeIntervalSince($0.wall) <= Self.memoryDuration
            } ?? false
        }
    }

    /// Apply the start rules to one session's ordinary verdict, `stepped`.
    mutating func judge(
        _ session: AgentSession,
        previous: AgentActivityTrigger.State,
        stepped: AgentActivityTrigger.State,
        at instant: Instant
    ) -> Verdict {
        var state = stepped
        let key = Key(pid: session.pid, agent: session.agent)
        let inWindow = windowStart.map { instant.awake - $0 < Self.wakeWindow } ?? false
        var track = tracks[session.pid].flatMap { $0.agent == session.agent ? $0 : nil }
            ?? Track(agent: session.agent, awaitsConfirmation: inWindow)
        var record = records[key]

        let cpuDecides = session.hookState == nil && !session.evidenceOnly
        let strong = session.hookState != nil ? stepped.isWorking : session.hasFreshEvidence
        let sample = max(session.cpuPercent, 0)
        var confirmed = false
        if cpuDecides {
            confirmed = track.read(
                sample, baseline: previous.baseline, working: previous.isWorking,
                at: instant.awake)
        } else {
            track.readings = []
            track.threshold = nil
        }
        let awaiting = track.awaitsConfirmation
        let remembered: Bool = {
            guard let record, let trusted = record.trusted,
                  instant.wall.timeIntervalSince(trusted.wall) <= Self.memoryDuration
            else { return false }
            return !awaiting || record.interrupted
        }()
        let guarded = cpuDecides && !session.hasFreshEvidence
            && (session.needsConfirmation || awaiting)
        // Only the start is guarded: a working session stops by today's rules.
        if guarded && !previous.isWorking {
            state.isWorking = confirmed || (remembered && stepped.isWorking)
        }
        if confirmed || strong { track.awaitsConfirmation = false }

        if track.awaitsConfirmation && !inWindow {
            if state.isWorking || !cpuDecides {
                track.awaitsConfirmation = false
            } else if track.readings.last?.over == false {
                // Released to the ordinary rules: forget the burst, or the
                // average it left behind would start work by itself.
                track.awaitsConfirmation = false
                state.average = sample
                state.baseline = min(state.baseline ?? sample, sample)
            }
        }

        if !state.isWorking || confirmed || strong {
            track.startedFromMemory = false
        } else if !previous.isWorking && guarded && remembered {
            track.startedFromMemory = true
        }
        let trusted = state.isWorking && (strong || confirmed || (
            !session.needsConfirmation && !inWindow
                && !track.awaitsConfirmation && !track.startedFromMemory))

        var resumed = false
        if trusted {
            record = Record(trusted: instant)
        } else if record?.interrupted == true, cpuDecides, !session.hasFreshEvidence {
            let until = record?.resumeUntil ?? instant.awake + Self.resumeBudget
            record?.resumeUntil = until
            resumed = !state.isWorking && instant.awake < until
        }
        records[key] = record

        track.isWorking = state.isWorking || resumed
        track.announces = state.isWorking
            || (resumed && record?.wasWorkingWhenInterrupted == true)
        tracks[session.pid] = track
        return Verdict(state: state, resumed: resumed, announces: track.announces)
    }

    /// Drop the readings of sessions that are gone. The memory stays: it ages
    /// out, and is never lost to a scan that came up empty.
    mutating func keepReadings(of pids: Set<Int32>) {
        tracks = tracks.filter { pids.contains($0.key) }
    }
}
