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

    /// Gift wraps addressed to `agent`, as relays deliver them. Wraps are
    /// backdated up to two days, so the subscription reaches that far back; the
    /// old wakes it replays are then dropped by their rumor's age.
    public func giftWraps(to agent: PublicKey) async throws -> AsyncStream<Event> {
        let notifications = client.notifications()
        let since = Date().addingTimeInterval(-HomeDataSpec.wrapBackdating)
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

    public func close() async {
        await client.shutdown()
    }
}
