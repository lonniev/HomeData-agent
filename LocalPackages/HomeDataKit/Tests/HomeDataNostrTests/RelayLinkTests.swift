import Foundation
import Network
import NostrSDK
import XCTest
@testable import HomeDataNostr

final class RelayLinkTests: XCTestCase {
    func testDuplicateRepliesAreAcceptedAndBlockedRepliesAreRefused() async throws {
        let duplicateOK = try TestRelay(ok: true, message: "duplicate: event already exists")
        let duplicateNotOK = try TestRelay(ok: false, message: "duplicate: event already exists")
        let blocked = try TestRelay(ok: false, message: "blocked: pubkey not allowed")
        let accepted = try TestRelay(ok: true, message: "")
        let relays = [duplicateOK, duplicateNotOK, blocked, accepted]
        defer { relays.forEach { $0.stop() } }

        var urls: [String] = []
        for relay in relays {
            urls.append(try await relay.start())
        }
        let link = try await RelayLink(relays: urls)
        let agent = Keys.generate()
        let events = [
            try HomeDataEvents.profile(nip05: "home-data-agent@tollbooth-dpyc.org", agent: agent),
            try HomeDataEvents.relayList(urls, agent: agent),
        ]
        do {
            let blockedURL = try RelayUrl.parse(url: urls[2]).description
            for event in events {
                let replies = try await link.publish([event])
                XCTAssertEqual(replies.count, urls.count)
                XCTAssertEqual(replies.compactMapValues { $0 }, [blockedURL: "blocked: pubkey not allowed"], "kind \(event.kind().asU16())")
            }
        } catch {
            await link.close()
            throw error
        }
        await link.close()
        for relay in relays {
            XCTAssertEqual(relay.eventCount(), events.count)
        }
    }
}

/// A loopback relay that answers every published event with the same NIP-01 OK reply.
private final class TestRelay: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "HomeDataTests.relay")
    private var connections: [NWConnection] = []
    private var events = 0
    private let ok: Bool
    private let message: String

    init(ok: Bool, message: String) throws {
        self.ok = ok
        self.message = message
        let parameters = NWParameters.tcp
        let websocket = NWProtocolWebSocket.Options()
        websocket.autoReplyPing = true
        parameters.defaultProtocolStack.applicationProtocols.insert(websocket, at: 0)
        listener = try NWListener(using: parameters, on: .any)
    }

    func start() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            var started = false
            listener.stateUpdateHandler = { [weak self] state in
                guard let self, !started else { return }
                switch state {
                case .ready:
                    started = true
                    if let port = self.listener.port {
                        continuation.resume(returning: "ws://127.0.0.1:\(port.rawValue)")
                    }
                case .failed(let error):
                    started = true
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else {
                    connection.cancel()
                    return
                }
                self.connections.append(connection)
                connection.start(queue: self.queue)
                self.receive(connection)
            }
            listener.start(queue: queue)
        }
    }

    private func receive(_ connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data,
               let array = try? JSONSerialization.jsonObject(with: data) as? [Any],
               array.count >= 2,
               array[0] as? String == "EVENT",
               let event = array[1] as? [String: Any],
               let id = event["id"] as? String {
                self.events += 1
                let reply = try! JSONSerialization.data(withJSONObject: ["OK", id, self.ok, self.message] as [Any])
                let context = NWConnection.ContentContext(
                    identifier: "reply", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
                connection.send(content: reply, contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
            }
            if error == nil {
                self.receive(connection)
            }
        }
    }

    func eventCount() -> Int {
        queue.sync { events }
    }

    func stop() {
        queue.sync {
            listener.cancel()
            connections.forEach { $0.cancel() }
            connections.removeAll()
        }
    }
}
