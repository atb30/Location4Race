import Combine
import Foundation

/// Control de sensores desde Track4Race.
///
/// Cada pocos segundos (y con cada posición enviada) la app manda a Track4Race
/// un informe de sus sensores Bluetooth y recoge las órdenes que haya dejado el
/// administrador: buscar, vincular, vincular el mejor de cada tipo, olvidar uno
/// u olvidar todos. Así el corredor no tiene que tocar nada.
@MainActor
final class RemoteSensorControl: ObservableObject {
    struct Command: Decodable {
        let id: String
        let action: String
        let sensorIds: [String]?
    }

    private struct Response: Decodable {
        let commands: [Command]
    }

    /// Último aviso para enseñar al corredor ("Tu equipo está buscando sensores").
    @Published private(set) var notice: String?

    private let sensors: CyclingSensors
    private let endpoint: URL?
    private let deviceID: @MainActor () -> String
    private let isTracking: @MainActor () -> Bool
    private var acks: [String] = []
    private var lastSync: TimeInterval?
    private var fastUntil: TimeInterval = 0
    private var inFlight = false
    /// nil hasta la primera respuesta de Track4Race; false si el dispositivo
    /// no está dado de alta (la pantalla de inicio lo muestra).
    @Published private(set) var isAuthorized: Bool?

    /// Puntos sin enviar y hora del más antiguo (para el aviso «Recuperando…» en Track4Race).
    private let backlog: @MainActor () -> (count: Int, oldest: Date?)

    init(sensors: CyclingSensors, deviceID: @escaping @MainActor () -> String, isTracking: @escaping @MainActor () -> Bool,
         backlog: @escaping @MainActor () -> (count: Int, oldest: Date?) = { (0, nil) }) {
        self.sensors = sensors
        self.deviceID = deviceID
        self.isTracking = isTracking
        self.backlog = backlog
        let base = (Bundle.main.object(forInfoDictionaryKey: "Track4RaceAPIBase") as? String).flatMap(URL.init(string:))
            ?? URL(string: "https://track4race.com")
        endpoint = base.flatMap { URL(string: "api/l4r/sensors", relativeTo: $0)?.absoluteURL }
    }

    /// Llamar a menudo: decide si toca sincronizar (cada 3 s con una orden en
    /// curso o buscando, cada 12 s en reposo, cada 5 min si no está autorizado).
    func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let busy = sensors.isScanning || now < fastUntil || !acks.isEmpty
        let interval: TimeInterval = isAuthorized == false ? 300 : (busy ? 3 : 12)
        if let lastSync, now - lastSync < interval { return }
        lastSync = now
        Task { await sync() }
    }

    private func sync() async {
        guard !inFlight, let endpoint else { return }
        let id = deviceID()
        guard id.hasPrefix("L4R-") else { return }
        inFlight = true
        defer { inFlight = false }

        var payload = sensors.remoteReport(at: Date())
        let sentAcks = acks
        payload["device"] = id
        payload["ack"] = sentAcks
        payload["tracking"] = isTracking()
        let waiting = backlog()
        payload["queued"] = waiting.count
        if let oldest = waiting.oldest { payload["oldestQueued"] = Int64(oldest.timeIntervalSince1970 * 1000) }
        payload["appVersion"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

        var request = URLRequest(url: endpoint, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        request.httpBody = body

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return }
            if http.statusCode == 404 { isAuthorized = false; return }
            guard (200..<300).contains(http.statusCode) else { return }
            isAuthorized = true
            acks.removeAll { sentAcks.contains($0) }
            let commands = try JSONDecoder().decode(Response.self, from: data).commands
            for command in commands where !acks.contains(command.id) {
                run(command)
                acks.append(command.id)
            }
            if !commands.isEmpty {
                fastUntil = ProcessInfo.processInfo.systemUptime + 90
                lastSync = nil // confirmar enseguida
            }
        } catch {
            // Sin cobertura: se reintenta en el siguiente tick.
        }
    }

    private func run(_ command: Command) {
        let ids = (command.sensorIds ?? []).compactMap(UUID.init(uuidString:))
        switch command.action {
        case "scan":
            notice = "Tu equipo está buscando sensores desde Track4Race."
            sensors.scan(for: 25)
        case "stopScan":
            sensors.stopScan()
        case "pair":
            notice = "Tu equipo ha conectado un sensor desde Track4Race."
            for id in ids { sensors.connect(id) }
        case "pairBest":
            notice = "Tu equipo ha conectado tus sensores desde Track4Race."
            sensors.connectBest()
        case "forget":
            notice = "Tu equipo ha quitado un sensor desde Track4Race."
            for id in ids { sensors.forget(id) }
        case "forgetAll":
            notice = "Tu equipo ha quitado tus sensores desde Track4Race."
            sensors.forgetAll()
        default:
            break
        }
    }
}
