import Testing
import Foundation
import Security
@testable import PercolateCore

@Test func helperPeerPolicyRefusesRoot() {
    #expect(!HelperPeerPolicy.shouldAccept(peerUID: 0, consoleUID: 501))
    #expect(!HelperPeerPolicy.shouldAccept(peerUID: 0, consoleUID: nil))
}

@Test func helperPeerPolicyAcceptsTheConsoleUser() {
    #expect(HelperPeerPolicy.shouldAccept(peerUID: 501, consoleUID: 501))
}

@Test func helperPeerPolicyRefusesADifferentLocalUser() {
    #expect(!HelperPeerPolicy.shouldAccept(peerUID: 502, consoleUID: 501))
}

@Test func helperPeerPolicyAllowsNonRootWhenThereIsNoConsoleUser() {
    #expect(HelperPeerPolicy.shouldAccept(peerUID: 501, consoleUID: nil))
}

@Test func peerRequirementNamesTheIdentifier() {
    let req = HelperService.peerRequirement(identifier: "io.github.oenderg.percolate")
    #expect(req.contains("identifier \"io.github.oenderg.percolate\""))
}

@Test func bundledPathsResolveBothDirections() {
    let helper = "/Applications/Percolate.app/Contents/MacOS/percolate-helper"
    #expect(HelperPeerPolicy.bundledAppExecutablePath(for: helper)
        == "/Applications/Percolate.app/Contents/MacOS/Percolate")
    let app = "/Applications/Percolate.app/Contents/MacOS/Percolate"
    #expect(HelperPeerPolicy.bundledHelperExecutablePath(for: app)
        == "/Applications/Percolate.app/Contents/MacOS/percolate-helper")
    #expect(HelperPeerPolicy.bundledAppExecutablePath(
        for: "/tmp/DerivedData/percolate-helper") == nil)
    #expect(HelperPeerPolicy.bundledHelperExecutablePath(
        for: "/tmp/DerivedData/Percolate") == nil)
}

@Test func pinnedRequirementPinsIdentifierToOnDiskCode() throws {
    let req = HelperPeerPolicy.pinnedPeerRequirement(
        identifier: "io.github.oenderg.percolate.helper", executablePath: "/bin/ls")
    let pinned = try #require(req)
    #expect(pinned.contains("identifier \"io.github.oenderg.percolate.helper\""))

    var requirement: SecRequirement?
    #expect(SecRequirementCreateWithString(pinned as CFString, SecCSFlags(rawValue: 0), &requirement)
        == errSecSuccess)
    #expect(requirement != nil)
}

@Test func pinnedRequirementUsesCdhashForAdHocCode() throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("percolate-adhoc-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let copy = dir.appendingPathComponent("tool").path
    try FileManager.default.copyItem(atPath: "/bin/echo", toPath: copy)
    let sign = Process()
    sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    sign.arguments = ["-f", "-s", "-", copy]
    try sign.run()
    sign.waitUntilExit()
    try #require(sign.terminationStatus == 0)

    let pinned = try #require(HelperPeerPolicy.pinnedPeerRequirement(
        identifier: "com.example.peer", executablePath: copy))
    #expect(pinned.contains("identifier \"com.example.peer\""))
    #expect(pinned.contains("cdhash"))
}

@Test func designatedRequirementIsNilForUnsignedOrMissingFiles() {
    let missing = FileManager.default.temporaryDirectory
        .appendingPathComponent("percolate-unsigned-\(UUID().uuidString)").path
    FileManager.default.createFile(atPath: missing, contents: Data("x".utf8))
    defer { try? FileManager.default.removeItem(atPath: missing) }
    #expect(HelperPeerPolicy.designatedRequirementText(executablePath: missing) == nil)
    #expect(HelperPeerPolicy.designatedRequirementText(executablePath: missing + ".nope") == nil)
    #expect(HelperPeerPolicy.pinnedPeerRequirement(
        identifier: "io.github.oenderg.percolate.helper", executablePath: missing) == nil)
}
