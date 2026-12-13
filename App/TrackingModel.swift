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
    /// About 30 minutes of reports at 2 s while there is no coverage.
    private var pending = ReportQueue<TrackingReport>(capacity: 900)
    private var lastReportedFix: Date?
    /// Uptime before which a failed send is not retried (avoids hammering a dead network).
    private var retryNotBefore: TimeInterval = 0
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
        pending.removeAll()
        lastReportedFix = nil
        retryNotBefore = 0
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
        guard endpoint != nil else { return }
        let reportInterval = MotionReportingPolicy.interval(isMoving: isMoving)
        let instant = ProcessInfo.processInfo.systemUptime
        if let lastAttempt, instant - lastAttempt < reportInterval - 0.25 {
            // Not time for a new report, but retry anything left over from a lost connection.
            pumpQueue()
            return
        }

        lastAttempt = instant
        if pending.isEmpty, sendTask == nil { retryNotBefore = 0 }
        let telemetry = isMoving ? sensors.telemetry(at: now) : CyclingTelemetry()
        pending.push(TrackingReport(location: location, telemetry: telemetry))
        pumpQueue()
    }

    /// Sends queued reports one after another, newest first. A new report
    /// never waits behind an older one, and a request in flight never blocks
    /// the next GPS fix from being queued.
    private func pumpQueue() {
        guard sendTask == nil, !pending.isEmpty, let endpoint,
              ProcessInfo.processInfo.systemUptime >= retryNotBefore else { return }
        let id = deviceID
        let client = TraccarOsmAndClient(endpoint: endpoint)
        sendTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let report = self.pending.popNewest() else { break }
                do {
                    try await client.send(report, deviceID: id)
                    guard !Task.isCancelled else { break }
                    if report.timestamp >= (self.lastReportedFix ?? .distantPast) {
                        self.lastReportedFix = report.timestamp
                        self.lastReport = Date()
                    }
                    let backlog = self.pending.count
                    self.message = backlog > 1
                        ? "Posición enviada · recuperando \(backlog) pendientes"
                        : "Posición enviada · cada \(Int(MotionReportingPolicy.interval(isMoving: self.isMoving))) s"
                } catch TrackingTransportError.notAuthorized {
                    // The server will not accept this ID; queuing more would only grow the backlog.
                    guard !Task.isCancelled else { break }
                    self.pending.removeAll()
                    self.message = TrackingTransportError.notAuthorized.localizedDescription
                    break
                } catch {
                    guard !Task.isCancelled else { break }
                    self.pending.restore(report) { $0.timestamp < $1.timestamp }
                    self.retryNotBefore = ProcessInfo.processInfo.systemUptime + 3
                    self.message = "Sin conexión · \(self.pending.count) posiciones en cola"
                    break
                }
            }
            if !Task.isCancelled { self?.sendTask = nil }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        message = "GPS no disponible: \(error.localizedDescription)"
    }
}
