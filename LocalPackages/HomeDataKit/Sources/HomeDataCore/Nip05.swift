import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A NIP-05 identifier, `name@domain`. The root identifier `_@domain` is
/// shown as the bare domain, as NIP-05 asks.
public struct Nip05Identifier: Equatable, Sendable {
    public let name: String
    public let domain: String

    public init(name: String, domain: String) {
        self.name = name
        self.domain = domain
    }

    /// What people read: `alice@example.com`, or `example.com` for `_@example.com`.
    public var display: String { name == "_" ? domain : "\(name)@\(domain)" }

    /// `https://<domain>/.well-known/nostr.json?name=<name>`.
    public var url: URL? {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = domain
        parts.path = "/.well-known/nostr.json"
        parts.queryItems = [URLQueryItem(name: "name", value: name)]
        return parts.url
    }

    /// Reads `name@domain`, `_@domain`, or a bare `domain` (the root identifier).
    /// The name and domain are lowercased. Returns `nil` when `text` is not one.
    public static func parse(_ text: String) -> Nip05Identifier? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let name: String
        let domain: String
        if let at = input.firstIndex(of: "@") {
            name = String(input[..<at])
            domain = String(input[input.index(after: at)...])
            guard !domain.contains("@") else { return nil }
        } else if input.contains(".") && !input.hasPrefix("npub1") {
            name = "_"
            domain = input
        } else {
            return nil
        }
        let nameOK = !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        let domainOK = labels.count >= 2 && labels.allSatisfy { label in
            !label.isEmpty && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
        guard nameOK, domainOK else { return nil }
        return Nip05Identifier(name: name, domain: domain)
    }
}

/// Why a key entry could not be turned into a pubkey.
public enum KeyLookupError: Error, Equatable, LocalizedError {
    /// Neither an npub, a hex pubkey, nor a NIP-05 identifier.
    case malformed(String)
    /// The domain answered, but lists no such name.
    case unknownName(String)
    /// The domain could not be reached, redirected, or did not answer with NIP-05 JSON.
    case unreachable(String)

    public var errorDescription: String? {
        switch self {
        case .malformed(let text): "\(text) is not an npub or a NIP-05 address."
        case .unknownName(let name): "\(name) is not listed by its domain."
        case .unreachable(let domain): "Could not look up \(domain)."
        }
    }
}

/// A key the owner entered, resolved to the hex pubkey the agent uses.
public struct ResolvedKey: Equatable, Sendable {
    /// Lowercase hex pubkey.
    public var hex: String
    /// The NIP-05 identifier it was entered as, for display; `nil` for an npub or hex key.
    public var alias: String?
}

/// Turns what the owner typed (an npub, a hex pubkey, or a NIP-05 identifier)
/// into a hex pubkey. The fetch is injected so the lookup is testable; the
/// app uses `urlSessionFetch`.
public struct KeyResolver: Sendable {
    public typealias Fetch = @Sendable (URL) async throws -> Data

    /// Parses an npub or hex pubkey to lowercase hex, or `nil` if it is neither.
    public typealias ParseKey = @Sendable (String) -> String?

    private let fetch: Fetch
    private let parseKey: ParseKey

    public init(parseKey: @escaping ParseKey, fetch: @escaping Fetch = KeyResolver.urlSessionFetch) {
        self.parseKey = parseKey
        self.fetch = fetch
    }

    public func resolve(_ text: String) async throws -> ResolvedKey {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hex = parseKey(input) { return ResolvedKey(hex: hex.lowercased(), alias: nil) }
        guard let identifier = Nip05Identifier.parse(input), let url = identifier.url else {
            throw KeyLookupError.malformed(input)
        }
        let data: Data
        do {
            data = try await fetch(url)
        } catch {
            throw KeyLookupError.unreachable(identifier.domain)
        }
        guard let document = try? JSONDecoder().decode(WellKnown.self, from: data) else {
            throw KeyLookupError.unreachable(identifier.domain)
        }
        guard let hex = document.names.first(where: { $0.key.lowercased() == identifier.name })?.value.lowercased(),
              hex.count == 64, hex.allSatisfy(\.isHexDigit) else {
            throw KeyLookupError.unknownName(identifier.display)
        }
        return ResolvedKey(hex: hex, alias: identifier.display)
    }

    private struct WellKnown: Decodable {
        let names: [String: String]
    }

    /// Fetches over HTTPS. NIP-05 says clients must ignore redirects, so a
    /// redirect is refused rather than followed.
    public static let urlSessionFetch: Fetch = { url in
        let (data, response) = try await URLSession.shared.data(from: url, delegate: RefuseRedirects())
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}

private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}

/// Whether the agent's configured NIP-05 names this agent's key. The app only
/// stores what the owner typed and publishes it in kind 0; the domain decides
/// which key the name belongs to, so a name can point at another key, for
/// example another device's.
public enum Nip05Check: Equatable, Sendable {
    /// The domain lists this name for this key.
    case verified
    /// The domain lists this name for a different key.
    case otherKey
    /// The domain lists no such name.
    case unlisted
    /// The domain could not be reached or did not answer with NIP-05 JSON.
    case unreachable

    /// Checks the identifier against the NIP-05 document the domain served.
    public static func check(identifier: Nip05Identifier, hex: String, document: Data) -> Nip05Check {
        guard let doc = try? JSONDecoder().decode(Names.self, from: document) else { return .unreachable }
        guard let listed = doc.names.first(where: { $0.key.lowercased() == identifier.name })?.value.lowercased() else {
            return .unlisted
        }
        return listed == hex.lowercased() ? .verified : .otherKey
    }

    private struct Names: Decodable {
        let names: [String: String]
    }
}
