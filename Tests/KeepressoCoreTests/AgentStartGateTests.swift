import Testing
import Foundation
@testable import KeepressoCore

private final class ScanMonitor: AgentActivityMonitoring {
    var current: AgentSnapshot = .empty
}

private final class RigClock: @unchecked Sendable {
    var wall = Date(timeIntervalSinceReferenceDate: 0)
    var awake: TimeInterval = 1_000
}

private final class RigAssertions: PowerAsserting {
    private(set) var held: Set<PowerAssertionKind> = []
    func apply(_ kinds: Set<PowerAssertionKind>, reason: String) { held = kinds }
}

/// The real trigger inside its grace wrapper, gate and session, fed one `ps`
/// scan every four seconds.
@MainActor
private final class Rig {
    static let interval: TimeInterval = 4

    let clock = RigClock()
    let monitor = ScanMonitor()
    let gate: TriggerGateController
    let controller: SessionController
    private var scans: UInt64 = 0

    init(grace: TimeInterval = 60) {
        let clock = clock
        let monitor = monitor
        let factory = TriggerFactory(
            agents: monitor, now: { clock.wall }, uptime: { clock.awake })
        gate = TriggerGateController(factory: factory, now: { clock.wall })
        gate.rebuild(
            rules: [.agentActivity(AgentRule(grace: grace))], combine: .any, enabled: true)
        controller = SessionController(assertions: RigAssertions(), now: { clock.wall })
        // The app holds a session until the first scan after a discard.
        controller.triggerObservationsReady = { monitor.current != .empty }
        controller.triggerGate = gate.engine
    }

    var trigger: AgentActivityTrigger {
        let rule = gate.engine!.triggers[0]
        return ((rule as? GracePeriodTrigger)?.wrappedTrigger ?? rule) as! AgentActivityTrigger
    }

    /// An agent counts as working, grace aside.
    var working: Bool { trigger.isSatisfied() }
    /// The rule holds the session, grace included.
    var held: Bool { gate.engine!.isSatisfied() }

    func scan(_ sessions: AgentSession..., after interval: TimeInterval = Rig.interval) {
        clock.wall += interval
        clock.awake += interval
        scans += 1
        monitor.current = AgentSnapshot(sessions: sessions, scan: scans)
        controller.reconcile(now: clock.wall)
    }

    func scan(_ session: AgentSession, times: Int) {
        for _ in 0..<times { scan(session) }
    }

    /// What the app does before a sleep and again after it.
    func discard() {
        gate.invalidateProcessObservations()
        monitor.current = .empty
        controller.reconcile(now: clock.wall)
    }

    /// `willSleep`, the sleep itself, then `didWake` and the changed wake time.
    func sleep(_ seconds: TimeInterval) {
        discard()
        clock.wall += seconds
        discard()
        discard()
    }
}

/// `opencode serve`: CPU here is its children's.
private func serve(_ cpu: Double, fresh: Bool = false, pid: Int32 = 10) -> AgentSession {
    AgentSession(
        pid: pid, agent: "opencode", tty: nil, cpuPercent: cpu,
        hasFreshEvidence: fresh, sharedServer: true)
}

/// A terminal agent known only by its CPU.
private func cli(_ cpu: Double, agent: String = "aider", pid: Int32 = 20) -> AgentSession {
    AgentSession(pid: pid, agent: agent, tty: "s001", cpuPercent: cpu)
}

private func hooked(_ state: AgentHooks.HookSessionState, cpu: Double = 0) -> AgentSession {
    AgentSession(pid: 30, agent: "claude", tty: "s002", cpuPercent: cpu, hookState: state)
}

@Test func onlyTheOpenCodeServerIsMarkedAsShared() {
    typealias Sample = PSAgentActivityMonitor.ProcessSample
    let sessions = PSAgentActivityMonitor.sessions(from: [
        Sample(pid: 10, ppid: 1, pcpu: 1, tty: nil, command: "opencode serve --service"),
        Sample(pid: 20, ppid: 1, pcpu: 1, tty: "s001", command: "opencode"),
        Sample(pid: 30, ppid: 1, pcpu: 1, tty: "s002", command: "claude"),
    ])
    #expect(sessions.map(\.sharedServer) == [true, false, false])
}

// MARK: - Must not start

@MainActor
@Test func serverBurstsOfOneAndTwoScansDoNotStart() {
    let rig = Rig()
    var started = false
    for burst in [1, 2, 1, 2] {
        for _ in 0..<burst { rig.scan(serve(140)); started = started || rig.held }
        for _ in 0..<6 { rig.scan(serve(0.2)); started = started || rig.held }
    }
    #expect(!started)
}

@MainActor
@Test func threeHitsWithinAFewSecondsDoNotConfirm() {
    let rig = Rig()
    for _ in 0..<4 { rig.scan(serve(90), after: 1) }
    #expect(!rig.working)
}

@MainActor
@Test(arguments: [57.0, 119, 156], [serve(0), cli(0)])
func wakeBurstsDoNotStart(peak: Double, agent: AgentSession) {
    func at(_ cpu: Double) -> AgentSession {
        var session = agent
        session.cpuPercent = cpu
        return session
    }
    // The burst is the first scan, the second, or two scans long.
    for burst in [[peak], [1, peak], [peak, 40]] {
        let rig = Rig()
        rig.scan(at(0.3), times: 5)
        rig.sleep(3_600)
        var started = false
        for cpu in burst + Array(repeating: 1, count: 30) {
            rig.scan(at(cpu))
            started = started || rig.held
        }
        #expect(!started, "burst \(burst)")
    }
}

@MainActor
@Test(arguments: [14, 15], [serve(0), cli(0)])
func aBurstAtTheEndOfTheWakeWindowLeavesNoAverageBehind(quiet: Int, agent: AgentSession) {
    func at(_ cpu: Double) -> AgentSession {
        var session = agent
        session.cpuPercent = cpu
        return session
    }
    let rig = Rig()
    rig.scan(at(0.3), times: 5)
    rig.sleep(3_600)
    rig.scan(at(1), times: quiet)
    var started = false
    for cpu in [119.0, 1, 1, 1, 1] {
        rig.scan(at(cpu))
        started = started || rig.held
    }
    #expect(!started)
}

@MainActor
@Test func reconnectsNeverExtendTheMemoryOfRealWork() {
    let rig = Rig()
    rig.scan(serve(30, fresh: true), times: 5)
    let realEnd = rig.clock.wall
    var lastHeld = realEnd
    var startsWhileRemembered = 0
    // Two hours with a reconnect every five minutes.
    for _ in 0..<24 {
        rig.scan(serve(0.2), times: 74)
        rig.scan(serve(140))
        if rig.working, rig.clock.wall.timeIntervalSince(realEnd) < 30 * 60 {
            startsWhileRemembered += 1
        }
        for _ in 0..<20 {
            rig.scan(serve(0.2))
            if rig.held { lastHeld = rig.clock.wall }
        }
    }
    #expect(startsWhileRemembered > 0)
    // The last remembered burst, its average settling, then the grace.
    #expect(lastHeld.timeIntervalSince(realEnd) <= 30 * 60 + 30 + 60)
}

@MainActor
@Test(arguments: [serve(0, fresh: true), cli(60)])
func anAgentDoneFiveMinutesBeforeTheSleepIsNotExempt(atWork: AgentSession) {
    var idle = atWork
    idle.cpuPercent = 0.2
    idle.hasFreshEvidence = false
    var burst = idle
    burst.cpuPercent = 119

    let rig = Rig()
    rig.scan(atWork, times: 5)
    rig.scan(idle, times: 75)
    #expect(!rig.held)
    rig.sleep(60)
    var started = false
    for session in [burst] + Array(repeating: idle, count: 10) {
        rig.scan(session)
        started = started || rig.held
    }
    #expect(!started)
}

// MARK: - Must start or stay on

@MainActor
@Test(arguments: [hooked(.working), serve(0, fresh: true)])
func strongSignalsStartOnTheFirstScan(session: AgentSession) {
    let awake = Rig()
    awake.scan(session)
    #expect(awake.working)
    #expect(awake.controller.isActive)

    let woken = Rig()
    woken.scan(serve(0.2))
    woken.sleep(3_600)
    woken.scan(session)
    #expect(woken.working)
    #expect(woken.controller.isActive)
}

@MainActor
@Test func aBusyServerChildStartsWithinThreeScans() {
    let rig = Rig()
    rig.scan(serve(0.2), times: 5)
    rig.scan(serve(30), times: 2)
    #expect(!rig.working)
    rig.scan(serve(30))
    #expect(rig.working)
}

@MainActor
@Test func aServerChildWithOneQuietScanInFourStartsAndStaysOn() {
    let rig = Rig()
    rig.scan(serve(0.2), times: 5)
    for cpu in [30.0, 30, 0, 30] { rig.scan(serve(cpu)) }
    #expect(rig.working)
    for _ in 0..<20 {
        for cpu in [30.0, 30, 0, 30] {
            rig.scan(serve(cpu))
            #expect(rig.held)
        }
    }
}

@MainActor
@Test(arguments: [serve(0), cli(0)])
func aSteadyLoadAfterAWakeStartsFromItsFirstScan(agent: AgentSession) {
    var busy = agent
    busy.cpuPercent = 40
    let rig = Rig()
    rig.scan(agent)
    rig.sleep(3_600)
    rig.scan(busy, times: 2)
    #expect(!rig.working)
    rig.scan(busy)
    #expect(rig.working)
    rig.scan(busy, times: 30)
    #expect(rig.working)
}

@MainActor
@Test(arguments: [serve(0), cli(0)])
func aSteadyLoadJustOverTheThresholdAfterAWakeStarts(agent: AgentSession) {
    var idle = agent
    idle.cpuPercent = 1
    var busy = agent
    busy.cpuPercent = 1 + AgentActivityTrigger.onDeltaPercent
    let rig = Rig()
    rig.scan(idle)
    rig.sleep(3_600)
    rig.scan(idle)
    rig.scan(busy, times: 3)
    #expect(rig.working)
}

@MainActor
@Test(arguments: [serve(0), cli(0)])
func aSmallSteadyLoadDoesNotStayOnForever(agent: AgentSession) {
    var idle = agent
    idle.cpuPercent = 1
    var busy = agent
    busy.cpuPercent = 1 + AgentActivityTrigger.onDeltaPercent
    let rig = Rig()
    rig.scan(idle)
    rig.sleep(3_600)
    rig.scan(idle)
    rig.scan(busy, times: 3)
    #expect(rig.working)
    // The baseline catches up with the load, and it stays caught up.
    rig.scan(busy, times: 300)
    #expect(!rig.working)
    var restarted = false
    for _ in 0..<300 {
        rig.scan(busy)
        restarted = restarted || rig.working
    }
    #expect(!restarted)
}

@MainActor
@Test func anInterruptedAgentStaysOnAfterALongSleepUntilItsBudgetRunsOut() {
    let rig = Rig()
    rig.scan(cli(60), times: 5)
    rig.sleep(30 * 60)
    #expect(rig.controller.isActive)

    // On at the first scan, for sixty seconds of awake time.
    for _ in 0..<15 {
        rig.scan(cli(0.3))
        #expect(rig.working)
        #expect(rig.controller.isActive)
    }
    rig.scan(cli(0.3))
    #expect(!rig.working)
    // The rule's own grace follows.
    #expect(rig.controller.isActive)
    rig.scan(cli(0.3), times: 15)
    #expect(!rig.controller.isActive)
}

@MainActor
@Test func anAgentTrustedJustBeforeTheSleepCountsAsInterrupted() {
    let rig = Rig()
    rig.scan(serve(0, fresh: true), times: 3)
    rig.scan(serve(0.2), times: 5)
    #expect(!rig.working)
    rig.sleep(30 * 60)
    rig.scan(serve(0.2))
    #expect(rig.working)
    #expect(rig.gate.agentCause() == AgentCause(agent: "opencode", signal: .resumed))
}

@MainActor
@Test func anotherSleepDoesNotRefillTheResumeBudget() {
    let rig = Rig()
    rig.scan(cli(60), times: 5)
    rig.sleep(30 * 60)
    var resumedScans = 0
    for round in 0..<6 {
        for _ in 0..<5 {
            rig.scan(cli(0.3))
            if rig.working { resumedScans += 1 }
        }
        if round < 5 { rig.sleep(600) }
    }
    // Sixty seconds of awake time in total, four per scan.
    #expect(resumedScans >= 12 && resumedScans <= 16)
    #expect(!rig.working)
}

@MainActor
@Test func trustedWorkRefillsTheResumeBudget() {
    let rig = Rig()
    rig.scan(serve(0, fresh: true), times: 3)
    rig.sleep(600)
    rig.scan(serve(0.2), times: 10)
    rig.scan(serve(0, fresh: true))
    rig.sleep(600)
    for _ in 0..<15 {
        rig.scan(serve(0.2))
        #expect(rig.working)
    }
}

@MainActor
@Test func aScanBetweenWillSleepAndTheSleepKeepsTheInterruption() {
    let rig = Rig()
    rig.scan(cli(60), times: 5)
    rig.discard()
    rig.scan(cli(0.3))
    rig.sleep(30 * 60)
    rig.scan(cli(0.3))
    #expect(rig.working)
    #expect(rig.controller.isActive)
}

@MainActor
@Test func theSleepDoesNotAgeAnInterruptedAgentsMemory() {
    let interrupted = Rig()
    interrupted.scan(serve(0, fresh: true), times: 3)
    interrupted.sleep(2 * 3_600)
    interrupted.scan(serve(0.2), times: 20)
    #expect(!interrupted.working)
    interrupted.scan(serve(60))
    #expect(interrupted.working)

    // Done well before the sleep: the wall clock has expired the memory.
    let finished = Rig()
    finished.scan(serve(0, fresh: true), times: 3)
    finished.scan(serve(0.2), times: 75)
    finished.sleep(2 * 3_600)
    finished.scan(serve(0.2), times: 20)
    finished.scan(serve(60))
    #expect(!finished.working)
}

@MainActor
@Test func aGoneOrReplacedProcessIsNotResumed() {
    for other in [cli(0.3, agent: "goose"), cli(0.3, pid: 21)] {
        let rig = Rig()
        rig.scan(cli(60), times: 5)
        rig.sleep(600)
        rig.scan(other)
        #expect(!rig.working)
    }
}

@MainActor
@Test func aHookStillDecidesForAnInterruptedAgent() {
    let rig = Rig()
    rig.scan(hooked(.working))
    rig.sleep(600)
    rig.scan(hooked(.idle, cpu: 60))
    #expect(!rig.working)
}

@MainActor
@Test func theIdleHookFiresOnceForAResumedAgentThatWasWorking() {
    let rig = Rig()
    rig.scan(cli(60), times: 5)
    rig.sleep(600)
    var edges = 0
    for _ in 0..<30 {
        rig.scan(cli(0.3))
        if rig.gate.agentJustWentIdle() { edges += 1 }
    }
    #expect(edges == 1)
}

@MainActor
@Test func theIdleHookDoesNotRepeatForAnAgentDoneBeforeTheSleep() {
    let rig = Rig()
    rig.scan(serve(0, fresh: true), times: 3)
    rig.scan(serve(0.2))
    #expect(rig.gate.agentJustWentIdle())
    rig.sleep(600)
    var edges = 0
    for _ in 0..<30 {
        rig.scan(serve(0.2))
        if rig.gate.agentJustWentIdle() { edges += 1 }
    }
    #expect(edges == 0)
}

@MainActor
@Test func realServerWorkWithQuietStretchesStaysOnWhileRemembered() {
    let rig = Rig()
    rig.scan(serve(30, fresh: true), times: 3)
    // Twenty rounds of a short burst and forty seconds of quiet, about 15 min.
    for _ in 0..<20 {
        rig.scan(serve(0.2), times: 10)
        #expect(rig.held)
        rig.scan(serve(60))
        #expect(rig.working)
    }
}

@MainActor
@Test func anAwakeAgentFirstSeenBusyStartsAtOnce() {
    let rig = Rig()
    rig.scan(cli(60))
    #expect(rig.working)

    // Also one that appears once the wake window has passed.
    let woken = Rig()
    woken.scan(serve(0.2))
    woken.sleep(3_600)
    woken.scan(serve(0.2), times: 16)
    woken.scan(serve(0.2), cli(60))
    #expect(woken.working)
}
