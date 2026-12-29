import SwiftUI
import AppKit

struct AboutView: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
                .padding(.top, 4)

            VStack(spacing: 4) {
                Text(verbatim: "Percolate")
                    .font(.title.bold())
                Text(L("Version %@", AppInfo.versionString))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Text("A menu-bar app that keeps your Mac awake on your terms.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()
                .padding(.vertical, 2)

            Text(verbatim: "An unofficial fork of Keepresso by Gyorgy. Not affiliated with or endorsed by the Keepresso project or pueev OÜ.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 14) {
                Link(destination: AppInfo.repository) { Text(verbatim: "Percolate on GitHub") }
                Link(destination: AppInfo.Original.repository) { Text(verbatim: "Original Keepresso") }
            }
            .font(.callout)

            Text("GNU GPL v3.0")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(28)
        .frame(width: 360)
        .tint(.percolateBrew)
        .glassWindowBackground()
        .centersAndFrontsWindow()
    }
}
