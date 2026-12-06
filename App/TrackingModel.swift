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
    let sensors = CyclingSensors()
    private(set) var remote: RemoteSensorControl!

    private let locationManager = CLLocationManager()
    private let endpoint: URL?
    private var lastAttempt: TimeInterval?
    private var sendTask: Task<Void, Never>?
    private var isMoving = false
    private let trackingPreferenceKey = "location4race.tracking-enabled"

    private var wantsTracking: Bool {
        get { UserDefaults.standard.bool(forKey: trackingPreferenceKey) }
        set { UserDefaults.standard.set(newValue, forKey: trackingPreferenceKey) }
    }

    override init() {
        endpoint = (Bundle.main.object(forInfoDictionaryKey: "TraccarOsmAndEndpoint") as? String).flatMap(URL.init(string:))
        super.init()
        remote = RemoteSensorControl(
            sensors: sensors,
            deviceID: { [weak self] in self?.deviceID ?? "" },
            isTracking: { [weak self] in self?.isTracking ?? false }
        )
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = kCLDistanceFilterNone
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
        sendTask?.cancel()
        sendTask = nil
        lastAttempt = nil
        isMoving = false
        message = "Seguimiento detenido"
    }

    private func beginUpdates() {
        guard !isTracking else { return }
        isTracking = true
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.startUpdatingLocation()
        locationManager.startMonitoringSignificantLocationChanges()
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
        let now = Date()
        // Con la app en segundo plano, cada posición es la ocasión de recoger
        // las órdenes de sensores que haya dejado Track4Race.
        remote.tick()
        guard isTracking, let location = locations.last, location.horizontalAccuracy >= 0,
              (-1...8).contains(now.timeIntervalSince(location.timestamp)) else { return }
        if location.speed >= 0 {
            isMoving = MotionReportingPolicy.isMoving(speed: location.speed, wasMoving: isMoving)
        }
        guard sendTask == nil, let endpoint else { return }
        let reportInterval = MotionReportingPolicy.interval(isMoving: isMoving)
        let instant = ProcessInfo.processInfo.systemUptime
        if let lastAttempt, instant - lastAttempt < reportInterval { return }

        lastAttempt = instant
        message = "Enviando posición…"
        let id = deviceID
        let telemetry = isMoving ? sensors.telemetry(at: now) : CyclingTelemetry()
        sendTask = Task {
            defer { if !Task.isCancelled { sendTask = nil } }
            do {
                try Task.checkCancellation()
                try await TraccarOsmAndClient(endpoint: endpoint).send(location: location, deviceID: id, telemetry: telemetry)
                guard !Task.isCancelled else { return }
                lastReport = Date()
                message = "Posición enviada · próxima en unos \(Int(reportInterval)) s"
            } catch {
                guard !Task.isCancelled else { return }
                message = "No se pudo enviar la posición: \(error.localizedDescription)"
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        message = "GPS no disponible: \(error.localizedDescription)"
    }
}
