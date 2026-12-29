import Foundation

/// How precisely the owner shares where the agent runs (SPEC.md, "Agent location").
public enum LocationPrecision: String, Codable, CaseIterable, Sendable {
    /// Not shared: snapshots carry no `agent_location`.
    case off
    /// Coordinates rounded to 0.1°, about 11 km, with the town and region.
    case city
    /// Coordinates as the device located itself (within about 100 m).
    case exact
}

/// Where the agent is running, as the snapshot's optional `agent_location`
/// carries it. Only readers on the allowlist can open it.
public struct AgentLocation: Codable, Equatable, Sendable {
    public var lat: Double
    public var lon: Double
    /// `city` or `exact`; never `off`, which sends no location.
    public var precision: LocationPrecision
    /// "Town, Region" from reverse geocoding; `nil` when that found nothing.
    public var place: String?
    /// When the device located itself.
    public var at: Date

    /// A location is located again only when the last one is this old.
    public static let refreshInterval: TimeInterval = 60 * 60
    /// Decimal places kept for each precision: 0.1° for a town, 0.00001° (about a metre) for exact.
    static let decimals: [LocationPrecision: Double] = [.city: 1, .exact: 5]

    public init(lat: Double, lon: Double, precision: LocationPrecision, place: String?, at: Date) {
        self.lat = lat
        self.lon = lon
        self.precision = precision
        self.place = place
        self.at = at
    }

    /// The fix as the owner chose to share it, with its coordinates rounded to
    /// `precision`; `nil` for `off`.
    public static func shared(lat: Double, lon: Double, place: String?, at: Date,
                              precision: LocationPrecision) -> AgentLocation? {
        guard let places = decimals[precision] else { return nil }
        let scale = pow(10, places)
        return AgentLocation(lat: (lat * scale).rounded() / scale, lon: (lon * scale).rounded() / scale,
                             precision: precision, place: place, at: at)
    }

    /// Whether to locate again: never located, or located an hour ago or more.
    public static func isDue(lastLocated: Date?, now: Date) -> Bool {
        guard let lastLocated else { return true }
        return now.timeIntervalSince(lastLocated) >= refreshInterval
    }

    /// "Town, Region" from a reverse-geocoded placemark's parts, else the
    /// country, else `nil`. Blank parts are skipped and a region that repeats
    /// the town is not said twice.
    public static func placeName(locality: String?, region: String?, country: String?) -> String? {
        let parts = [locality, region].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let named = parts.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if !named.isEmpty { return named.joined(separator: ", ") }
        let land = country?.trimmingCharacters(in: .whitespaces) ?? ""
        return land.isEmpty ? nil : land
    }

    enum CodingKeys: String, CodingKey {
        case lat, lon, precision, place, at
    }

    /// `place` goes out as `null` when unknown, as the spec types it.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(lat, forKey: .lat)
        try c.encode(lon, forKey: .lon)
        try c.encode(precision, forKey: .precision)
        try c.encode(place, forKey: .place)
        try c.encode(at, forKey: .at)
    }
}
