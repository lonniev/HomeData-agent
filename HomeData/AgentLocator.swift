import CoreLocation
import HomeDataCore
import Observation

/// Where this iPhone or iPad is, used only to set the Home's location
/// (SPEC.md, "Home location"). One fix and one reverse geocode, never
/// continuous tracking. The Mac does not compile Core Location in and never
/// asks for a location.
@MainActor @Observable
final class AgentLocator: NSObject, CLLocationManagerDelegate {
    /// The newest fix and its place name, kept unrounded.
    private(set) var fix: (location: CLLocation, place: String?)?
    /// The owner, or a device policy, has not allowed location.
    private(set) var denied = false
    /// Called on the main actor when a fix and its place name are ready.
    var onFix: (() -> Void)?

    #if !targetEnvironment(macCatalyst)
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let geocoder = CLGeocoder()
    #endif

    override init() {
        super.init()
        #if !targetEnvironment(macCatalyst)
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        #endif
    }

    /// Asks for one fix. Does nothing on a Mac.
    func requestFix() {
        #if !targetEnvironment(macCatalyst)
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
        #endif
    }

    #if !targetEnvironment(macCatalyst)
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
                MainActor.assumeIsolated {
                    self?.fix = (location, place)
                    self?.onFix?()
                }
            }
        }
    }

    /// A failed fix leaves the last one in place.
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
    #endif
}
