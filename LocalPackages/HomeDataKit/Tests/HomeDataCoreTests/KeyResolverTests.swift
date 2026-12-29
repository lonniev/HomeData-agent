import Foundation
import XCTest
@testable import HomeDataCore

final class KeyResolverTests: XCTestCase {
    let alice = String(repeating: "a1", count: 32)
    let npub = "npub1" + String(repeating: "q", count: 20)

    /// Stands in for rust-nostr's parser: accepts the test npub and 64-hex keys.
    var parseKey: KeyResolver.ParseKey {
        let npub = npub, alice = alice
        return { text in
            if text == npub { return alice }
            if text.count == 64, text.allSatisfy(\.isHexDigit) { return text }
            return nil
        }
    }

    func resolver(_ body: @escaping @Sendable (URL) throws -> String, seen: SeenURLs = SeenURLs()) -> KeyResolver {
        KeyResolver(parseKey: parseKey, fetch: { url in
            await seen.add(url)
            return Data(try body(url).utf8)
        })
    }

    func testAValidIdentifierResolvesToItsHexKey() async throws {
        let seen = SeenURLs()
        let key = try await resolver({ _ in "{\"names\": {\"alice\": \"\(self.alice)\"}}" }, seen: seen)
            .resolve("alice@example.com")
        XCTAssertEqual(key, ResolvedKey(hex: alice, alias: "alice@example.com"))
        let urls = await seen.urls.map(\.absoluteString)
        XCTAssertEqual(urls, ["https://example.com/.well-known/nostr.json?name=alice"])
    }

    func testAnUnknownNameFails() async {
        await assertThrows(KeyLookupError.unknownName("bob@example.com")) {
            try await self.resolver { _ in "{\"names\": {\"alice\": \"\(self.alice)\"}}" }.resolve("bob@example.com")
        }
    }

    func testMalformedInputFailsWithoutFetching() async {
        let seen = SeenURLs()
        for text in ["", "alice@", "@example.com", "alice@@example.com", "not a key", "al ice@example.com"] {
            await assertThrows(KeyLookupError.malformed(text)) {
                try await self.resolver({ _ in "{}" }, seen: seen).resolve(text)
            }
        }
        let count = await seen.urls.count
        XCTAssertEqual(count, 0)
    }

    func testIdentifiersAreCaseInsensitive() async throws {
        let seen = SeenURLs()
        let key = try await resolver({ _ in "{\"names\": {\"Alice\": \"\(self.alice.uppercased())\"}}" }, seen: seen)
            .resolve("  Alice@Example.COM ")
        XCTAssertEqual(key, ResolvedKey(hex: alice, alias: "alice@example.com"))
        let urls = await seen.urls.map(\.absoluteString)
        XCTAssertEqual(urls, ["https://example.com/.well-known/nostr.json?name=alice"])
    }

    func testTheRootIdentifierIsAcceptedAsUnderscoreOrBareDomain() async throws {
        for text in ["_@example.com", "example.com"] {
            let key = try await resolver { url in
                XCTAssertEqual(url.query, "name=_")
                return "{\"names\": {\"_\": \"\(self.alice)\"}}"
            }.resolve(text)
            XCTAssertEqual(key, ResolvedKey(hex: alice, alias: "example.com"))
        }
    }

    func testAnNpubOrHexKeyPassesThroughWithoutFetching() async throws {
        let seen = SeenURLs()
        let fromNpub = try await resolver({ _ in "{}" }, seen: seen).resolve(" \(npub) ")
        XCTAssertEqual(fromNpub, ResolvedKey(hex: alice, alias: nil))
        let hex = String(repeating: "B2", count: 32)
        let fromHex = try await resolver({ _ in "{}" }, seen: seen).resolve(hex)
        XCTAssertEqual(fromHex, ResolvedKey(hex: hex.lowercased(), alias: nil))
        let count = await seen.urls.count
        XCTAssertEqual(count, 0)
    }

    func testAnUnreachableDomainOrBadDocumentFails() async {
        await assertThrows(KeyLookupError.unreachable("example.com")) {
            try await self.resolver { _ in throw URLError(.notConnectedToInternet) }.resolve("alice@example.com")
        }
        await assertThrows(KeyLookupError.unreachable("example.com")) {
            try await self.resolver { _ in "<html>" }.resolve("alice@example.com")
        }
        await assertThrows(KeyLookupError.unknownName("alice@example.com")) {
            try await self.resolver { _ in "{\"names\": {\"alice\": \"not-a-key\"}}" }.resolve("alice@example.com")
        }
    }

    func assertThrows(_ expected: KeyLookupError, _ body: () async throws -> ResolvedKey,
                      file: StaticString = #filePath, line: UInt = #line) async {
        do {
            let key = try await body()
            XCTFail("resolved to \(key)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? KeyLookupError, expected, file: file, line: line)
        }
    }
}

actor SeenURLs {
    var urls: [URL] = []
    func add(_ url: URL) { urls.append(url) }
}

