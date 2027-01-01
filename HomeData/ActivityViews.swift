import HomeDataCore
import HomeDataNostr
import SwiftUI

/// One activity log entry: what happened, why, and when. Repeats read
/// "Refused, 12 times since 12:50 AM".
struct ActivityRow<Event: ActivityEvent>: View {
    let entry: ActivityLog<Event>.Entry

    private var title: String {
        entry.count == 1 ? entry.event.title
            : "\(entry.event.repeatedTitle), \(entry.count) times since \(entry.first.shortStamp)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.callout)
                Spacer()
                Text(entry.last.shortStamp).font(.caption).foregroundStyle(.secondary)
            }
            if let detail = entry.event.detail {
                Text(detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One relay's connection and what it said about the recent batches of reports.
struct RelayDetailView: View {
    @Environment(Agent.self) private var agent
    let url: String
    /// Clears what presented this sheet. `dismiss` often did nothing here.
    let close: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ValueRow("Address", url)
                    if let relay = agent.relays.first(where: { $0.url == url }) {
                        ValueRow("Connected", relay.connected ? "Yes" : "No")
                        if let refused = relay.refused { ValueRow("Agent's profile refused", refused) }
                    }
                }
                Section {
                    let entries = agent.relayLog(url)?.entries ?? []
                    if entries.isEmpty {
                        Text("No reports sent yet.").foregroundStyle(.secondary)
                    }
                    ForEach(entries) { ActivityRow(entry: $0) }
                } header: {
                    Text("Recent batches")
                } footer: {
                    Text("Kept on this device until the app restarts.")
                }
            }
            .navigationTitle(StatusStrip.host(url))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) }
            }
        }
    }
}

extension Date {
    /// The time alone for today, otherwise the full stamp.
    var shortStamp: String {
        Calendar.current.isDateInToday(self) ? formatted(date: .omitted, time: .shortened) : stamp
    }
}
