import CoreLocation
import OutageKit

/// Finds the alerts.in.ua location from the Mac geolocation.
/// The API has no search by coordinates. Thus: CoreLocation → reverse geocoding in Ukrainian →
/// match in the UID table (`AlertLocations.match`).
@MainActor
final class LocationResolver: NSObject, CLLocationManagerDelegate {
    enum ResolveError: LocalizedError {
        case denied
        case failed(String)
        case notInTable(String)

        var errorDescription: String? {
            switch self {
            case .denied: tr("Доступ до геопозиції заборонено. Дозвольте його в «Системні параметри → Конфіденційність і безпека → Служби геолокації».", "Location access denied. Allow it in System Settings → Privacy & Security → Location Services.")
            case .failed(let m): tr("Не вдалося визначити геопозицію: \(m)", "Could not determine location: \(m)")
            case .notInTable(let place): tr("Не знайдено «\(place)» у списку регіонів alerts.in.ua. Оберіть місто вручну.", "“\(place)” is not in the alerts.in.ua region list. Choose the city manually.")
            }
        }
    }

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation, Error>?
    private var timeout: Task<Void, Never>?
    /// The maximum time to wait for the first coordinate (Wi-Fi positioning on a Mac can take some seconds).
    private static let timeoutSeconds: UInt64 = 30

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func resolve() async throws -> AlertLocation {
        let location = try await currentLocation()
        let placemarks = try await CLGeocoder().reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "uk_UA"))
        guard let p = placemarks.first else { throw ResolveError.failed(tr("геокодер нічого не повернув", "the geocoder returned nothing")) }
        log.info("Geocoded: area=\(p.administrativeArea ?? "nil", privacy: .public) subArea=\(p.subAdministrativeArea ?? "nil", privacy: .public) locality=\(p.locality ?? "nil", privacy: .public)")
        guard let match = AlertLocations.bundled.match(oblast: p.administrativeArea, locality: p.locality, raion: p.subAdministrativeArea) else {
            throw ResolveError.notInTable([p.locality, p.administrativeArea].compactMap { $0 }.joined(separator: ", "))
        }
        return match
    }

    private func currentLocation() async throws -> CLLocation {
        switch manager.authorizationStatus {
        case .denied, .restricted: throw ResolveError.denied
        default: break
        }
        return try await withCheckedThrowingContinuation { c in
            continuation?.resume(throwing: ResolveError.failed(tr("запит перервано", "request interrupted")))
            continuation = c
            timeout = Task { [weak self] in
                try? await Task.sleep(nanoseconds: Self.timeoutSeconds * 1_000_000_000)
                guard !Task.isCancelled else { return }
                self?.finish(.failure(ResolveError.failed(tr("не вдалося отримати координати за \(Self.timeoutSeconds) с. Перевірте, що Wi-Fi увімкнено", "no coordinates within \(Self.timeoutSeconds) s. Check that Wi-Fi is on"))))
            }
            if manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else {
                manager.startUpdatingLocation()
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard self.continuation != nil else { return }
            switch self.manager.authorizationStatus {
            case .denied, .restricted: self.finish(.failure(ResolveError.denied))
            case .notDetermined: break
            default: self.manager.startUpdatingLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in self.finish(.success(last)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // `locationUnknown` is a temporary error: CoreLocation has no coordinates yet and tries again
        // (see the CLError.locationUnknown documentation). Wait until the timeout.
        if (error as? CLError)?.code == .locationUnknown { return }
        let message = (error as? CLError)?.code == .denied ? ResolveError.denied.localizedDescription : error.localizedDescription
        Task { @MainActor in self.finish(.failure(ResolveError.failed(message))) }
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        manager.stopUpdatingLocation()
        timeout?.cancel()
        timeout = nil
        continuation?.resume(with: result)
        continuation = nil
    }
}
