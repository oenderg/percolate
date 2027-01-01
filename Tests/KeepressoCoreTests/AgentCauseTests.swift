import Testing
import Foundation
@testable import KeepressoCore

private final class CauseMonitor: AgentActivityMonitoring {
    var current: AgentSnapshot = .empty
    func show(_ sessions: [AgentSession]) { current = AgentSnapshot(sessions: sessions) }
}

private final class CauseAssertions: PowerAsserting {
    private(set) var held: Set<PowerAssertionKind> = []
    func apply(_ kinds: Set<PowerAssertionKind>, reason: String) { held = kinds }
}

private func agent(
    pid: Int32, _ name: String, cpu: Double = 0, fresh: Bool = false,
    hook: AgentHooks.HookSessionState? = nil
) -> AgentSession {
    AgentSession(
        pid: pid, agent: name, tty: nil, cpuPercent: cpu,
        hasFreshEvidence: fresh, hookState: hook)
}

@MainActor
private func gate(_ monitor: CauseMonitor, rules: [TriggerRule]) -> TriggerGateController {
    let gate = TriggerGateController(factory: TriggerFactory(agents: monitor))
    gate.rebuild(rules: rules, combine: .any, enabled: true)
    return gate
}

@MainActor
@Test func agentCauseNamesTheStrongestWorkingSignal() {
    let monitor = CauseMonitor()
    let gate = gate(monitor, rules: [.agentActivity(AgentRule(grace: 60))])

    monitor.show([agent(pid: 1, "aider", cpu: 60)])
    gate.engine?.tick()
    #expect(gate.agentCause() == AgentCause(agent: "aider", signal: .cpu))

    monitor.show([agent(pid: 1, "aider", cpu: 60), agent(pid: 2, "codex", fresh: true)])
    gate.engine?.tick()
    #expect(gate.agentCause() == AgentCause(agent: "codex", signal: .file))

    monitor.show([
        agent(pid: 1, "aider", cpu: 60), agent(pid: 2, "codex", fresh: true),
        agent(pid: 3, "claude", hook: .working),
    ])
    gate.engine?.tick()
    #expect(gate.agentCause() == AgentCause(agent: "claude", signal: .hook))
}

@MainActor
@Test func agentCauseIsNilWhenNoAgentRuleContributes() {
    let monitor = CauseMonitor()
    let gate = gate(monitor, rules: [.agentActivity(AgentRule(grace: 60))])
    monitor.show([agent(pid: 1, "aider", cpu: 0.1)])
    gate.engine?.tick()
    #expect(gate.agentCause() == nil)
}

@MainActor
@Test func aTriggerStartLogsTheAgentAndSignal() throws {
    let monitor = CauseMonitor()
    let gate = gate(monitor, rules: [.agentActivity(AgentRule(grace: 60))])
    let controller = SessionController(assertions: CauseAssertions())
    controller.triggerAgentCause = { gate.agentCause() }
    controller.triggerGate = gate.engine

    monitor.show([agent(pid: 1, "claude", hook: .working)])
    controller.reconcile()

    let event = try #require(controller.log.events.last)
    #expect(event.kind == .triggerFired)
    #expect(event.agent == "claude")
    #expect(event.signal == .hook)
}
