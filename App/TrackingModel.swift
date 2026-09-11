@preconcurrency import CoreLocation
import Combine
import Foundation
import Location4RaceCore

@MainActor
final class TrackingModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var deviceID = ""
    @Published private(set) var message = "Preparando identificador…"
    @Published private(set) var lastReport: Date?
    @Published private(set) var isTracking = false
    @Published private(set) var isConfigured = false

    private let locationManager = CLLocationManager()
    private let endpoint: URL?
    private var lastAttempt: Date = .distantPast
    private var lastObservedLocation: CLLocation?
    private var lastMovementAt: Date = .distantPast
    private var sending = false
    private let trackingPreferenceKey = "location4race.tracking-enabled"

    private var wantsTracking: Bool {
        get { UserDefaults.standard.bool(forKey: trackingPreferenceKey) }
        set { UserDefaults.standard.set(newValue, forKey: trackingPreferenceKey) }
    }

    override init() {
        endpoint = (Bundle.main.object(forInfoDictionaryKey: "TraccarOsmAndEndpoint") as? String).flatMap(URL.init(string:))
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = 1
        locationManager.activityType = .fitness
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.showsBackgroundLocationIndicator = true
        do {
            deviceID = try DeviceIdentity.readOrCreate()
            isConfigured = endpoint?.scheme?.lowercased() == "https" && endpoint?.host != nil
            message = isConfigured ? "Listo para iniciar" : "Servicio de seguimiento sin configurar"
            if wantsTracking {
                Task { @MainActor [weak self] in self?.resumeTrackingIfPossible() }
            }
        } catch {
            message = error.localizedDescription
        }
    }

    func toggleTracking() {
        isTracking ? stopTracking() : startTracking()
    }

    func startTracking() {
        guard !deviceID.isEmpty else { return }
        guard isConfigured else {
            message = "El servicio aún no está configurado en Track4Race."
            return
        }
        guard CLLocationManager.locationServicesEnabled() else {
            message = "Activa Localización en los ajustes del iPhone."
            return
        }
        wantsTracking = true
        switch locationManager.authorizationStatus {
        case .notDetermined:
            message = "Autoriza la ubicación siempre para iniciar el seguimiento."
            locationManager.requestAlwaysAuthorization()
        case .authorizedAlways:
            beginUpdates()
        case .authorizedWhenInUse:
            message = "Cambia el permiso a «Siempre» para continuar con la pantalla bloqueada."
            locationManager.requestAlwaysAuthorization()
        case .denied, .restricted:
            message = "Permiso de ubicación denegado. Actívalo en Ajustes."
        @unknown default:
            message = "No se puede determinar el permiso de ubicación."
        }
    }

    func stopTracking() {
        locationManager.stopUpdatingLocation()
        locationManager.stopMonitoringSignificantLocationChanges()
        locationManager.allowsBackgroundLocationUpdates = false
        wantsTracking = false
        isTracking = false
        message = "Seguimiento detenido"
    }

    private func beginUpdates() {
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.startUpdatingLocation()
        locationManager.startMonitoringSignificantLocationChanges()
        isTracking = true
        message = "Buscando señal GPS…"
    }

    private func resumeTrackingIfPossible() {
        guard wantsTracking, isConfigured, CLLocationManager.locationServicesEnabled() else { return }
        if locationManager.authorizationStatus == .authorizedAlways {
            beginUpdates()
        } else {
            message = "Abre Location4Race y permite la ubicación «Siempre»."
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard wantsTracking else { return }
        if manager.authorizationStatus == .authorizedAlways { beginUpdates() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard isTracking, !sending, let location = locations.last, location.horizontalAccuracy >= 0 else { return }
        guard Date().timeIntervalSince(location.timestamp) < 30 else { return }
        guard let endpoint else { return }

        let displacement = lastObservedLocation?.distance(from: location) ?? 0
        let speed = max(location.speed, 0)
        let reliableDisplacement = location.horizontalAccuracy <= 25 && displacement >= 5
        if speed >= 0.5 || reliableDisplacement {
            lastMovementAt = Date()
        }
        let reportInterval = MotionReportingPolicy.interval(
            speedMetersPerSecond: speed,
            displacementMeters: reliableDisplacement ? displacement : 0,
            secondsSinceMovement: Date().timeIntervalSince(lastMovementAt)
        )
        lastObservedLocation = location
        guard Date().timeIntervalSince(lastAttempt) >= reportInterval else { return }

        lastAttempt = Date()
        sending = true
        message = "Enviando posición…"
        let id = deviceID
        Task {
            defer { sending = false }
            do {
                try await TraccarOsmAndClient(endpoint: endpoint).send(location: location, deviceID: id)
                lastReport = Date()
                message = "Posición enviada · próxima en unos \(Int(reportInterval)) s"
            } catch {
                message = "No se pudo enviar la posición: \(error.localizedDescription)"
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        message = "GPS no disponible: \(error.localizedDescription)"
    }
}
