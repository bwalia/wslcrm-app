import CoreLocation
import Foundation

// MARK: - Address from GPS

/// Where the phone is, as an address, worked out on the phone (CoreLocation + reverse geocoding).
struct PDPlace: Equatable, Sendable {
    var latitude: Double
    var longitude: Double
    var addressLine1: String?
    var town: String?
    var postcode: String?
}

@MainActor
struct PDPlaceFinder {
    func currentPlace() async -> PDPlace? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(Self.uiTestArgument) {
            return PDPlace(latitude: 53.9576, longitude: -1.0827, addressLine1: "7 Mill Lane", town: "York", postcode: "YO1 7AA")
        }
        #endif
        guard let fix = await LocationProvider().currentCoordinates(timeout: .seconds(10)) else { return nil }
        var place = PDPlace(latitude: fix.latitude, longitude: fix.longitude)
        let location = CLLocation(latitude: fix.latitude, longitude: fix.longitude)
        if let mark = try? await CLGeocoder().reverseGeocodeLocation(location).first {
            place.addressLine1 = [mark.subThoroughfare, mark.thoroughfare].compactMap { $0 }.joined(separator: " ")
                .nilIfEmpty ?? mark.name
            place.town = mark.locality ?? mark.subAdministrativeArea
            place.postcode = mark.postalCode
        }
        return place
    }

    #if DEBUG
    /// `-UITestPlace`: a fixed location and address (the simulator has no GPS fix to give).
    static let uiTestArgument = "-UITestPlace"
    #endif
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
