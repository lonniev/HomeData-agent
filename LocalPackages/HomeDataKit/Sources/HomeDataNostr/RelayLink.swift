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

    /// Publishes the events and returns, for each relay that did not take the
    /// latest one, why: a relay can be connected and still refuse an event,
    /// for example "blocked: pubkey not allowed".
    @discardableResult
    public func publish(_ events: [Event]) async throws -> [String: String] {
        var refused: [String: String] = [:]
        for event in events {
            let output = try await client.sendEvent(event: event)
            // NIP-01: "duplicate:" means the relay already stores the event.
            refused = Dictionary(
                output.failed.filter { !$0.value.hasPrefix("duplicate:") }
                    .map { ($0.key.description, $0.value) },
                uniquingKeysWith: { _, last in last }
            )
        }
        return refused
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

    /// Whether each relay is connected now, for the dashboard. A relay that
    /// is not connected is asked to connect again, in case its own retries
    /// stopped.
    public func health() async -> [RelayHealth] {
        var health: [RelayHealth] = []
        for (_, relay) in await client.relays() {
            let connected = relay.status() == .connected
            if !connected { relay.connect() }
            health.append(RelayHealth(url: relay.url().description, connected: connected))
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
    /// Why the relay refused the latest event sent to it, if it did.
    public var refused: String?
    public var id: String { url }

    public init(url: String, connected: Bool, refused: String? = nil) {
        self.url = url
        self.connected = connected
        self.refused = refused
    }
}
