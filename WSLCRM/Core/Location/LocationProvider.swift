import CoreLocation
import Foundation

struct Coordinates: Sendable, Equatable, Codable {
    let latitude: Double
    let longitude: Double
}

struct LocationFix: Sendable, Equatable {
    let coordinates: Coordinates
    let accuracy: Double?
}

/// Why there was no usable fix, in words a person can act on (with a Settings button).
enum LocationProblem: Equatable, Sendable {
    /// Location Services are off for the whole phone.
    case servicesOff
    /// This app may not use location (denied, or restricted by a profile).
    case denied
    /// Precise Location is off for this app: the fix is kilometres out, so a site can't be confirmed.
    case approximate

    var message: String {
        switch self {
        case .servicesOff:
            "Location Services are off on this phone. Turn them on in Settings › Privacy & Security › Location Services."
        case .denied:
            "This app isn't allowed to use your location. In Settings, set Location to “While Using the App”."
        case .approximate:
            "Precise Location is off for this app, so it can't tell you're at the site. In Settings › Location, turn on Precise Location."
        }
    }
}

/// One-shot location fix, requested only at the moment of check-in/check-out.
/// Never blocks the action: denial, restriction or timeout return `nil`.
@MainActor
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var authorizationContinuation: CheckedContinuation<CLAuthorizationStatus, Never>?
    private var locationContinuation: CheckedContinuation<CLLocation?, Never>?
    /// Why the last `currentFix` had no usable location (nil when it was fine, or simply timed out).
    private(set) var problem: LocationProblem?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    func currentCoordinates(timeout: Duration = .seconds(8)) async -> Coordinates? {
        await currentFix(timeout: timeout)?.coordinates
    }

    /// The fix with its accuracy in metres (a shift punch sends both: the server allows for poor GPS).
    /// `precisePurpose`: a key of `NSLocationTemporaryUsageDescriptionDictionary`. With Precise Location off,
    /// iOS asks the person once for an exact fix, giving that reason; if they say no, `problem` is `.approximate`.
    func currentFix(timeout: Duration = .seconds(8), precisePurpose: String? = nil) async -> LocationFix? {
        problem = nil
        #if DEBUG
        // UI tests run against the stub server, where a system permission alert would block the
        // flow being tested. Check-in and check-out are designed to work without a fix anyway.
        if ProcessInfo.processInfo.arguments.contains(UITestSupport.launchArgument) { return nil }
        #endif
        guard CLLocationManager.locationServicesEnabled() else { problem = .servicesOff; return nil }

        var status = manager.authorizationStatus
        if status == .notDetermined {
            status = await withCheckedContinuation { continuation in
                authorizationContinuation = continuation
                manager.requestWhenInUseAuthorization()
            }
        }
        guard status == .authorizedWhenInUse || status == .authorizedAlways else { problem = .denied; return nil }
        if manager.accuracyAuthorization == .reducedAccuracy, let precisePurpose {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                // @Sendable: Core Location may call back off the main thread.
                manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: precisePurpose) { @Sendable _ in done.resume() }
            }
        }
        if manager.accuracyAuthorization == .reducedAccuracy { problem = .approximate }

        let location: CLLocation? = await withCheckedContinuation { continuation in
            locationContinuation = continuation
            manager.requestLocation()
            // Never hold up the check-in: give up after `timeout`.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: timeout)
                self?.resumeLocation(nil)
            }
        }
        return location.map {
            LocationFix(coordinates: Coordinates(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude),
                        accuracy: $0.horizontalAccuracy >= 0 ? $0.horizontalAccuracy : nil)
        }
    }

    private func resumeLocation(_ location: CLLocation?) {
        locationContinuation?.resume(returning: location)
        locationContinuation = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard status != .notDetermined else { return }
            self.authorizationContinuation?.resume(returning: status)
            self.authorizationContinuation = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        Task { @MainActor in self.resumeLocation(last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.resumeLocation(nil) }
    }
}
