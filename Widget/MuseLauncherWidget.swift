import WidgetKit
import SwiftUI

struct AccountQuickItem: Identifiable, Codable {
    let id: Int64
    let name: String
    let avatar: String
}

struct MuseWidgetEntry: TimelineEntry {
    let date: Date
    let accounts: [AccountQuickItem]
}

struct MuseWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> MuseWidgetEntry {
        MuseWidgetEntry(date: Date(), accounts: [
            AccountQuickItem(id: 1, name: "Muse 1", avatar: "M"),
            AccountQuickItem(id: 2, name: "Muse 2", avatar: "🔥")
        ])
    }

    func getSnapshot(in context: Context, completion: @escaping (MuseWidgetEntry) -> Void) {
        completion(MuseWidgetEntry(date: Date(), accounts: loadAccounts()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MuseWidgetEntry>) -> Void) {
        let entry = MuseWidgetEntry(date: Date(), accounts: loadAccounts())
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func loadAccounts() -> [AccountQuickItem] {
        guard let raw = UserDefaults.standard.string(forKey: "muse_accounts_json"),
              let data = raw.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return arr.prefix(4).compactMap { dict in
            guard let idNum = dict["id"] as? NSNumber, let name = dict["name"] as? String else { return nil }
            let avatar = (dict["avatar"] as? String) ?? String(name.prefix(1))
            return AccountQuickItem(id: idNum.int64Value, name: name, avatar: avatar)
        }
    }
}

struct MuseWidgetView: View {
    let entry: MuseWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Muse Launcher")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "sparkles")
                    .font(.caption)
                    .foregroundStyle(.blue)
            }

            if entry.accounts.isEmpty {
                Spacer()
                Text("Open Muse Launcher to add accounts")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(entry.accounts.prefix(4)) { acct in
                        Link(destination: URL(string: "muselauncher://open?account=\(acct.id)&fullscreen=1")!) {
                            HStack(spacing: 6) {
                                Text(String(acct.avatar.prefix(2)))
                                    .font(.caption.weight(.bold))
                                    .frame(width: 24, height: 24)
                                    .background(Color.blue.opacity(0.16))
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                Text(acct.name)
                                    .font(.caption2.weight(.medium))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(6)
                            .background(Color.secondary.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }
        }
        .padding(12)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

@main
struct MuseLauncherWidgetBundle: WidgetBundle {
    var body: some Widget {
        MuseAccountsWidget()
    }
}

struct MuseAccountsWidget: Widget {
    let kind: String = "MuseAccountsWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MuseWidgetProvider()) { entry in
            MuseWidgetView(entry: entry)
        }
        .configurationDisplayName("Muse Accounts")
        .description("Quickly jump straight into any isolated Muse account in fullscreen.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
