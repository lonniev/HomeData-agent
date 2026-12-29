import Foundation
import HomeDataCore
import NostrSDK

/// The agent's connection to its relays: it publishes wraps and hears the
/// wraps addressed to it. It only ever talks to relays (SPEC.md, "Reader behavior").
public final class RelayLink {
    private let client = Client()

    public init(relays: [String]) async throws {
        for relay in relays {
            _ = try await client.addRelay(url: RelayUrl.parse(url: relay))
        }
        await client.connect()
    }

    public func publish(_ events: [Event]) async throws {
        for event in events {
            _ = try await client.sendEvent(event: event)
        }
    }

    /// Gift wraps addressed to `agent`, as relays deliver them. Wraps carry
    /// their real time, and a wake counts for only 60 seconds, so the
    /// subscription reaches back no further than that.
    public func giftWraps(to agent: PublicKey) async throws -> AsyncStream<Event> {
        let notifications = client.notifications()
        let since = Date().addingTimeInterval(-HomeDataSpec.wakeLifetime)
        let filter = Filter()
            .kind(kind: Kind(kind: HomeDataSpec.giftWrapKind))
            .pubkey(pubkey: agent)
            .since(timestamp: HomeDataEvents.timestamp(since))
        _ = try await client.subscribe(target: ReqTarget.auto(filters: [filter]))
        return AsyncStream { continuation in
            let listening = Task {
                while let notification = await notifications.next() {
                    if case .newEvent(_, _, let event) = notification {
                        continuation.yield(event)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in listening.cancel() }
        }
    }

    /// Whether each relay is connected now, for the dashboard.
    public func health() async -> [RelayHealth] {
        var health: [RelayHealth] = []
        for (_, relay) in await client.relays() {
            health.append(RelayHealth(url: relay.url().description, connected: relay.status() == .connected))
        }
        return health.sorted { $0.url < $1.url }
    }

    public func close() async {
        await client.shutdown()
    }
}

/// One relay and whether the agent is connected to it.
public struct RelayHealth: Equatable, Sendable, Identifiable {
    public var url: String
    public var connected: Bool
    public var id: String { url }

    public init(url: String, connected: Bool) {
        self.url = url
        self.connected = connected
    }
}
