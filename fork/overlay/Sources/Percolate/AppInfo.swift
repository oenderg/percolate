import Foundation

enum AppInfo {
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? L("Unknown")
    }

    static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? L("Unknown")
    }

    static var versionString: String { "\(version) (\(build))" }

    static let repository = URL(string: "https://github.com/oenderg/percolate")!

    static let releases = repository.appendingPathComponent("releases")

    static let website = repository

    static let donate = repository

    enum Original {
        static let repository = URL(string: "https://github.com/gyorgysh/keepresso")!
        static let author = URL(string: "https://github.com/gyorgysh")!
    }
}
