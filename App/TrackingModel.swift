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
    @Published private(set) var locationPermission: CLAuthorizationStatus = .notDetermined
    /// Posiciones guardadas que aún no han llegado a Traccar.
    @Published private(set) var pendingCount = 0
    let sensors = CyclingSensors()
    private(set) var remote: RemoteSensorControl!
    /// Mensajes con la dirección del equipo, si este dispositivo es de staff.
    private(set) var inbox: StaffInbox!

    private let locationManager = CLLocationManager()
    private let endpoint: URL?
    private var lastAttempt: TimeInterval?
    private var sendTask: Task<Void, Never>?
    /// About 4 hours of reports at 2 s while there is no coverage. Saved to
    /// disk so nothing is lost if the app is closed before it is all sent:
    /// Track4Race builds each rider's activity history from these reports.
    private var pending = ReportQueue<TrackingReport>(capacity: 7200) {
        didSet { if pendingCount != pending.count { pendingCount = pending.count } }
    }
    private let store = PendingReportStore()
    private var lastPersist: TimeInterval = 0
    private var persistedCount = 0
    private var lastReportedFix: Date?
    /// Uptime before which a failed send is not retried (avoids hammering a dead network).
    private var retryNotBefore: TimeInterval = 0
    /// Envío por lotes de lo atrasado (se apaga si el servidor no lo admite).
    private var batchEnabled = true
    private var isMoving = false
    private let trackingPreferenceKey = "location4race.tracking-enabled"
    private let sessionKey = "location4race.session"

    /// Start time (epoch seconds) of the current activity, 0 when stopped.
    /// Kept across relaunches so a resumed ride stays one activity.
    private var session: Int64 {
        get { (UserDefaults.standard.object(forKey: sessionKey) as? NSNumber)?.int64Value ?? 0 }
        set { UserDefaults.standard.set(NSNumber(value: newValue), forKey: sessionKey) }
    }

    /// Inicio de la actividad en curso (para el cronómetro de la pantalla).
    var activityStart: Date? {
        session > 0 ? Date(timeIntervalSince1970: TimeInterval(session)) : nil
    }

    private var wantsTracking: Bool {
        get { UserDefaults.standard.bool(forKey: trackingPreferenceKey) }
        set { UserDefaults.standard.set(newValue, forKey: trackingPreferenceKey) }
    }

    override init() {
        endpoint = (Bundle.main.object(forInfoDictionaryKey: "TraccarOsmAndEndpoint") as? String).flatMap(URL.init(string:))
        super.init()
        let saved = store.load()
        pending = ReportQueue(capacity: 7200, elements: saved)
        persistedCount = pending.count
        remote = RemoteSensorControl(
            sensors: sensors,
            deviceID: { [weak self] in self?.deviceID ?? "" },
            isTracking: { [weak self] in self?.isTracking ?? false },
            backlog: { [weak self] in (self?.pending.count ?? 0, self?.pending.oldest?.timestamp) }
        )
        inbox = StaffInbox(deviceID: { [weak self] in self?.deviceID ?? "" })
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = kCLDistanceFilterNone
        locationManager.activityType = .fitness
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.showsBackgroundLocationIndicator = true
        locationPermission = locationManager.authorizationStatus
        do {
            deviceID = try DeviceIdentity.readOrCreate()
            isConfigured = endpoint?.scheme?.lowercased() == "https" && endpoint?.host != nil
            message = isConfigured ? "Listo para iniciar" : "Servicio de seguimiento sin configurar"
            if wantsTracking {
                Task { @MainActor [weak self] in self?.resumeTrackingIfPossible() }
            }
            if !pending.isEmpty {
                message = "\(pending.count) posiciones pendientes de enviar"
                Task { @MainActor [weak self] in self?.flushPending() }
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
        if !wantsTracking || session == 0 {
            session = Int64(Date().timeIntervalSince1970)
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
        session = 0
        // Lo que quede en cola se sigue enviando: forma parte de la actividad.
        lastAttempt = nil
        isMoving = false
        persistPending(force: true)
        message = pending.isEmpty
            ? "Seguimiento detenido"
            : "Seguimiento detenido · enviando \(pending.count) pendientes"
        flushPending()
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
        locationPermission = manager.authorizationStatus
        guard wantsTracking else { return }
        if manager.authorizationStatus == .authorizedAlways { beginUpdates() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let now = Date()
        // Con la app en segundo plano, cada posición es la ocasión de recoger
        // las órdenes de sensores que haya dejado Track4Race.
        remote.tick()
        inbox.tick()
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
        // Always drain the sensor averages so a stop is not mixed into the
        // first report after it; send them only while riding.
        let averaged = sensors.reportTelemetry(at: now)
        let telemetry = isMoving ? averaged : CyclingTelemetry()
        pending.push(TrackingReport(location: location, telemetry: telemetry, session: session))
        persistPending()
        pumpQueue()
    }

    /// Retries the backlog. Called every few seconds while the app is open,
    /// so reports left over after stopping, or from a previous run, get sent.
    func flushPending() {
        pumpQueue()
    }

    /// Saves the backlog at most every 15 s while it grows (and at once when
    /// forced or when it has just emptied), so a closed app loses little.
    private func persistPending(force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        if pending.isEmpty {
            guard persistedCount != 0 else { return }
        } else if !force, now - lastPersist < 15 {
            return
        }
        lastPersist = now
        persistedCount = pending.count
        store.save(pending.elements)
    }

    /// Sends queued reports one after another, newest first. A new report
    /// never waits behind an older one, and a request in flight never blocks
    /// the next GPS fix from being queued.
    private func pumpQueue() {
        guard sendTask == nil, !pending.isEmpty, let endpoint,
              ProcessInfo.processInfo.systemUptime >= retryNotBefore else { return }
        let id = deviceID
        let client = TraccarOsmAndClient(endpoint: endpoint)
        let batchClient = Track4RaceBatchClient()
        sendTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let newest = self.pending.newest else { break }
                // La posición más reciente va siempre sola y primero (mapa en
                // vivo); lo atrasado, en paquetes al histórico de Track4Race.
                if let batchClient, self.batchEnabled, self.pending.count >= 2,
                   newest.timestamp <= (self.lastReportedFix ?? .distantPast) {
                    let chunk = self.pending.popNewest(upTo: 300)
                    do {
                        try await batchClient.send(chunk, deviceID: id)
                        guard !Task.isCancelled else { break }
                        self.persistPending()
                        let backlog = self.pending.count
                        self.message = backlog > 0 ? "Recuperando datos guardados · quedan \(backlog)" : "Datos guardados enviados"
                        continue
                    } catch {
                        for report in chunk.reversed() { self.pending.restore(report) { $0.timestamp < $1.timestamp } }
                        guard !Task.isCancelled else { break }
                        if error is Track4RaceBatchClient.Unsupported {
                            self.batchEnabled = false // de uno en uno, como antes
                            continue
                        }
                        self.persistPending()
                        self.retryNotBefore = ProcessInfo.processInfo.systemUptime + 3
                        self.message = "Sin conexión · \(self.pending.count) posiciones en cola"
                        break
                    }
                }
                guard let report = self.pending.popNewest() else { break }
                do {
                    try await client.send(report, deviceID: id)
                    guard !Task.isCancelled else { break }
                    if report.timestamp >= (self.lastReportedFix ?? .distantPast) {
                        self.lastReportedFix = report.timestamp
                        self.lastReport = Date()
                    }
                    let backlog = self.pending.count
                    self.persistPending()
                    if !self.isTracking {
                        self.message = backlog > 0
                            ? "Seguimiento detenido · enviando \(backlog) pendientes"
                            : "Seguimiento detenido · todo enviado"
                    } else {
                        self.message = backlog > 1
                            ? "Posición enviada · recuperando \(backlog) pendientes"
                            : "Posición enviada · cada \(Int(MotionReportingPolicy.interval(isMoving: self.isMoving))) s"
                    }
                } catch TrackingTransportError.notAuthorized {
                    // The server will not accept this ID; queuing more would only grow the backlog.
                    guard !Task.isCancelled else { break }
                    self.pending.removeAll()
                    self.persistPending(force: true)
                    self.message = TrackingTransportError.notAuthorized.localizedDescription
                    break
                } catch {
                    guard !Task.isCancelled else { break }
                    self.pending.restore(report) { $0.timestamp < $1.timestamp }
                    self.persistPending()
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
