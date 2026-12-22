import SwiftUI

/// One linked project and its full license text (App/Resources/Licenses.json, made by scripts/collect-licenses.py).
struct LicenseEntry: Decodable, Identifiable, Hashable {
    let name: String
    let license: String
    let url: String
    let text: String
    var id: String { name }

    static let all: [LicenseEntry] = {
        guard let url = Bundle.main.url(forResource: "Licenses", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([LicenseEntry].self, from: data)) ?? []
    }()
}

/// PixPress ▸ About PixPress.
struct AboutView: View {
    @State private var selection: String? = "PixPress"

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "Version \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 18) {
                Image(nsImage: NSImage(named: "AppIcon") ?? NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 112, height: 112)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text("PixPress").font(.system(size: 26, weight: .bold)).foregroundStyle(Theme.textPrimary)
                    Text("\(version) · © 2026 Gabriel Jorby")
                    Text("""
                         Inspired by [Squoosh](https://github.com/GoogleChromeLabs/squoosh) by Google Chrome Labs: \
                         same codecs, same options. PixPress is not affiliated with Google.
                         """)
                    Text("""
                         Free software under the GNU GPL v3, without any warranty. \
                         [Source code](https://github.com/gabyu/PixPress)
                         """)
                    Text("Based in part on the work of the Independent JPEG Group.")
                }
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .tint(Theme.accent)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(20)
            Divider()
            HStack(spacing: 0) {
                List(LicenseEntry.all, selection: $selection) { entry in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.name).font(.system(size: 12.5))
                        Text(entry.license).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                }
                .frame(width: 220)
                Divider()
                licenseText
            }
        }
        .background(Theme.panel)
    }

    @ViewBuilder private var licenseText: some View {
        if let entry = LicenseEntry.all.first(where: { $0.id == selection }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let url = URL(string: entry.url) { Link(entry.url, destination: url).tint(Theme.accent) }
                    Text(entry.text)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.textPrimary)
                        .textSelection(.enabled)
                }
                .font(.system(size: 12))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .id(entry.id)  // back to the top for each project
            .background(Theme.canvas)
        } else {
            Color.clear
        }
    }
}
