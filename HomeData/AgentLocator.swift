import CoreLocation
import HomeDataCore
import Observation

/// Where this device is, for the snapshot's optional `agent_location`
/// (SPEC.md, "Agent location"). It locates at most once an hour, and only
/// while the owner shares a location: one low-accuracy fix and one reverse
/// geocode, never continuous tracking. Asks for when-in-use permission the
/// first time it is needed; without it, snapshots simply carry no location.
@MainActor @Observable
final class AgentLocator: NSObject, CLLocationManagerDelegate {
    /// The newest fix and its place name, kept unrounded; each snapshot rounds it.
    private(set) var fix: (location: CLLocation, place: String?)?
    /// The owner, or a device policy, has not allowed location.
    private(set) var denied = false

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let geocoder = CLGeocoder()
    @ObservationIgnored private var askedAt: Date?

    override init() {
        super.init()
        manager.delegate = self
        // A town is the default precision; a hundred metres is plenty for exact and spares the battery.
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    /// The location to put in a snapshot now, rounded to `precision`; `nil`
    /// for Off, before the first fix, or without permission. Asks for a new fix
    /// in the background when the last ask is an hour old, so a snapshot never waits on it.
    func current(_ precision: LocationPrecision, now: Date = Date()) -> AgentLocation? {
        guard precision != .off else { return nil }
        if AgentLocation.isDue(lastLocated: askedAt, now: now) {
            askedAt = now
            locate()
        }
        guard let fix else { return nil }
        let coordinate = fix.location.coordinate
        return AgentLocation.shared(lat: coordinate.latitude, lon: coordinate.longitude, place: fix.place,
                                    at: fix.location.timestamp, precision: precision)
    }

    private func locate() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            denied = true
            fix = nil
        default:
            denied = false
            manager.requestLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            switch manager.authorizationStatus {
            case .notDetermined:
                break
            case .denied, .restricted:
                denied = true
                fix = nil
            default:
                denied = false
                // Permission just arrived: locate now rather than an hour from now.
                if fix == nil { manager.requestLocation() }
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard let location = locations.last else { return }
            geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, _ in
                let mark = placemarks?.first
                let place = AgentLocation.placeName(locality: mark?.locality, region: mark?.administrativeArea,
                                                    country: mark?.country)
                MainActor.assumeIsolated { self?.fix = (location, place) }
            }
        }
    }

    /// A failed fix leaves the last one in place; the next try is an hour on.
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
