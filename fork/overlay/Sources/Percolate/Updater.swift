import AppKit

@MainActor
protocol Updating {
    var canCheckForUpdates: Bool { get }

    var updateAvailable: Bool { get }

    func checkForUpdates()
}

extension Updating {
    var updateAvailable: Bool { false }
}

/// Nightly builds have no update feed, so checking opens the releases page.
@MainActor
final class SparkleUpdater: Updating {
    let canCheckForUpdates = true

    func checkForUpdates() {
        NSWorkspace.shared.open(AppInfo.releases)
    }
}
