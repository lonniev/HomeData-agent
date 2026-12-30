import Foundation

/// The Home's location, shared by the patron's devices through iCloud
/// key-value storage under `homeLocation.<home id>` (SPEC.md, "Home location").
///
/// An iPhone or iPad captures it once, and it stays until someone taps
/// "Set Home location to here". The Mac never locates itself; it reads this.
public struct HomeLocation: Codable, Equatable, Sendable {
    public var lat: Double
    public var lon: Double
    /// The precision chosen when it was captured. Snapshots use the current setting.
    public var precision: LocationPrecision
    public var place: String?
    /// When the device located itself.
    public var at: Date
    /// The name of the iPhone or iPad that set it.
    public var fromDevice: String

    public init(lat: Double, lon: Double, precision: LocationPrecision, place: String?, at: Date, fromDevice: String) {
        self.lat = lat
        self.lon = lon
        self.precision = precision
        self.place = place
        self.at = at
        self.fromDevice = fromDevice
    }

    enum CodingKeys: String, CodingKey {
        case lat, lon, precision, place, at
        case fromDevice = "from_device"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(lat, forKey: .lat)
        try c.encode(lon, forKey: .lon)
        try c.encode(precision, forKey: .precision)
        try c.encode(place, forKey: .place)
        try c.encode(at, forKey: .at)
        try c.encode(fromDevice, forKey: .fromDevice)
    }
}

public enum HomeLocationSync {
    /// iCloud key for one Home's location.
    public static func key(homeID: String) -> String { "homeLocation.\(homeID)" }

    /// Capture automatically only while this Home has no location yet.
    /// After that the stored location is sticky.
    public static func shouldCaptureAutomatically(stored: HomeLocation?, precision: LocationPrecision,
                                                  canLocate: Bool) -> Bool {
        canLocate && precision != .off && stored == nil
    }

    /// The later capture wins. A missing side yields the other.
    public static func merge(_ local: HomeLocation?, _ remote: HomeLocation?) -> HomeLocation? {
        switch (local, remote) {
        case (nil, let remote): return remote
        case (let local, nil): return local
        case (let local?, let remote?): return remote.at >= local.at ? remote : local
        }
    }

    /// A capture stored at exact coordinates, so a later change of precision
    /// can still round it. `nil` when sharing is off.
    public static func captured(lat: Double, lon: Double, place: String?, at: Date,
                                fromDevice: String, precision: LocationPrecision) -> HomeLocation? {
        guard let exact = AgentLocation.shared(lat: lat, lon: lon, place: place, at: at, precision: .exact),
              precision != .off else { return nil }
        return HomeLocation(lat: exact.lat, lon: exact.lon, precision: precision, place: place,
                            at: at, fromDevice: fromDevice)
    }

    /// What a snapshot carries: the sticky Home location, rounded to the
    /// current precision. `nil` when sharing is off or nothing is stored.
    public static func payload(_ stored: HomeLocation?, precision: LocationPrecision) -> AgentLocation? {
        guard let stored else { return nil }
        return AgentLocation.shared(lat: stored.lat, lon: stored.lon, place: stored.place,
                                    at: stored.at, precision: precision)
    }
}
