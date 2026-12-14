import AudioToolbox
import Combine
import Foundation
import UIKit
import UserNotifications

/// Mensajes entre la dirección del equipo (Track4Race) y este dispositivo,
/// cuando lo lleva un miembro del staff (auxiliar, mecánico, coche…).
///
/// Cada pocos segundos pregunta a Track4Race si hay mensajes nuevos de la
/// carrera en curso. Los que llegan suenan y vibran (o salen como
/// notificación con la app en segundo plano) y se guardan en el teléfono para
/// seguir viéndolos sin cobertura. Las respuestas que no se pueden enviar se
/// guardan y se mandan al recuperar la señal.
@MainActor
final class StaffInbox: ObservableObject {
    struct Audio: Codable, Equatable { let mime: String?; let duration: Double? }
    struct Message: Codable, Identifiable, Equatable {
        let id: String
        let from: String          // "director" o "staff"
        let author: String?
        let kind: String          // text, quick, voice
        let text: String
        let audio: Audio?
        let race_key: String?
        let created_at: String
        var delivered_at: String?
        var read_at: String?
        var isMine: Bool { from == "staff" }
        var date: Date { ISO8601DateFormatter.withFraction.date(from: created_at) ?? ISO8601DateFormatter().date(from: created_at) ?? Date() }
    }
    struct Outgoing: Codable, Identifiable, Equatable {
        let id: String; let kind: String; let text: String; let createdAt: Date
        /// Mensaje de voz guardado en el teléfono hasta que se pueda enviar.
        var audioFile: String? = nil
        var duration: Double? = nil
        /// El servidor lo rechazó: se queda a la vista con el motivo para reintentarlo.
        var error: String? = nil
    }

    private struct Inbox: Decodable {
        let staff: Bool
        let name: String?
        let role: String?
        let race_key: String?
        let quick: [String]?
        let messages: [Message]
    }

    /// Qué es este dispositivo para Track4Race: decide qué pantallas ve.
    enum Access: String, Codable {
        case unknown   // aún no se ha podido preguntar
        case pending   // no está dado de alta: solo se muestra su identificador
        case rider     // corredor/a
        case staff     // miembro del staff
    }

    @Published private(set) var access: Access = .unknown
    @Published private(set) var memberName = ""
    @Published private(set) var role = ""
    @Published private(set) var quick: [String] = []
    @Published private(set) var messages: [Message] = []
    @Published private(set) var outgoing: [Outgoing] = []
    @Published private(set) var online = true
    /// Último mensaje de la dirección aún sin abrir (para el aviso en pantalla).
    @Published var banner: Message?
    /// La pantalla de mensajes está abierta: lo que llega se da por leído.
    var isViewing = false

    private let deviceID: @MainActor () -> String
    private let base: URL?
    private var lastSync: TimeInterval?
    private var inFlight = false
    private var raceKey = ""
    private var pendingRead: Set<String> = []
    private var hasSynced = false
    private let storeKey = "location4race.staff-inbox"

    var unreadCount: Int { messages.filter { !$0.isMine && $0.read_at == nil }.count }

    init(deviceID: @escaping @MainActor () -> String) {
        self.deviceID = deviceID
        base = (Bundle.main.object(forInfoDictionaryKey: "Track4RaceAPIBase") as? String).flatMap(URL.init(string:))
            ?? URL(string: "https://track4race.com")
        load()
    }

    /// Llamar a menudo: cada 4 s si es staff, cada 2 min si aún no lo es.
    func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        // Sin dar de alta se pregunta a menudo para cambiar de pantalla en cuanto
        // el administrador lo registra; un corredor, de vez en cuando por si pasa a staff.
        let interval: TimeInterval = access == .rider ? 60 : 4
        if let lastSync, now - lastSync < interval { return }
        lastSync = now
        Task { await sync() }
    }

    func refreshNow() { lastSync = nil; tick() }

    func audioURL(for message: Message) -> URL? {
        guard let base else { return nil }
        var components = URLComponents(url: base.appendingPathComponent("api/l4r/messages/audio/\(message.id)"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "device", value: deviceID())]
        return components?.url
    }

    /// Marca como leídos los mensajes de la dirección (al abrir la pantalla).
    func markAllRead() {
        let ids = messages.filter { !$0.isMine && $0.read_at == nil }.map(\.id)
        guard !ids.isEmpty else { return }
        let stamp = ISO8601DateFormatter.withFraction.string(from: Date())
        messages = messages.map { m in var m = m; if ids.contains(m.id) { m.read_at = stamp }; return m }
        pendingRead.formUnion(ids)
        banner = nil
        save()
        refreshNow()
    }

    func send(_ text: String, kind: String = "text") {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        outgoing.append(Outgoing(id: UUID().uuidString, kind: kind, text: String(body.prefix(500)), createdAt: Date()))
        save()
        Task { await flushOutgoing(); await sync() }
    }

    /// Envía un mensaje de voz grabado (m4a). Se guarda primero en el teléfono
    /// para no perderlo si no hay cobertura.
    func sendVoice(recording: URL, duration: Double) {
        let id = UUID().uuidString
        let name = "\(id).m4a"
        do {
            try FileManager.default.createDirectory(at: Self.voiceDir, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: recording, to: Self.voiceDir.appendingPathComponent(name))
        } catch { return }
        outgoing.append(Outgoing(id: id, kind: "voice", text: "", createdAt: Date(), audioFile: name, duration: duration))
        save()
        Task { await flushOutgoing(); await sync() }
    }

    /// Vuelve a intentar un mensaje que el servidor rechazó.
    func retry(_ id: String) {
        guard let i = outgoing.firstIndex(where: { $0.id == id }) else { return }
        outgoing[i].error = nil
        save()
        Task { await flushOutgoing(); await sync() }
    }

    func discard(_ id: String) {
        guard let item = outgoing.first(where: { $0.id == id }) else { return }
        if let file = item.audioFile { try? FileManager.default.removeItem(at: Self.voiceDir.appendingPathComponent(file)) }
        outgoing.removeAll { $0.id == id }
        save()
    }

    static var voiceDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("staff-voice", isDirectory: true)
    }

    // MARK: - Red

    private func post(_ path: String, _ payload: [String: Any]) async throws -> (Data, Int) {
        guard let base else { throw URLError(.badURL) }
        var request = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: payload["audio_base64"] == nil ? 8 : 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private func flushOutgoing() async {
        let id = deviceID()
        guard id.hasPrefix("L4R-") else { return }
        for item in outgoing where item.error == nil {
            do {
                var payload: [String: Any] = ["device": id, "kind": item.kind, "text": item.text]
                var audioURL: URL?
                if let file = item.audioFile {
                    let url = Self.voiceDir.appendingPathComponent(file)
                    guard let data = try? Data(contentsOf: url) else { markFailed(item.id, "No se encuentra la grabación"); continue }
                    payload["audio_base64"] = data.base64EncodedString()
                    payload["audio_mime"] = "audio/mp4"
                    payload["audio_duration"] = item.duration ?? 0
                    audioURL = url
                }
                let (body, status) = try await post("api/l4r/messages/send", payload)
                // Rechazado por el servidor: no se borra; queda a la vista con el motivo.
                if [400, 403, 413].contains(status) {
                    let reason = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["error"] as? String
                    markFailed(item.id, reason ?? (status == 413 ? "El servidor no admite audios tan grandes" : "El servidor lo ha rechazado (\(status))"))
                    continue
                }
                guard (200..<300).contains(status) else { online = status != 0; return }
                outgoing.removeAll { $0.id == item.id }
                if let audioURL { try? FileManager.default.removeItem(at: audioURL) }
                save()
            } catch {
                online = false
                return
            }
        }
    }

    private func markFailed(_ id: String, _ reason: String) {
        guard let i = outgoing.firstIndex(where: { $0.id == id }) else { return }
        outgoing[i].error = reason
        save()
    }

    private func sync() async {
        guard !inFlight else { return }
        let id = deviceID()
        guard id.hasPrefix("L4R-") else { return }
        inFlight = true
        defer { inFlight = false }
        await flushOutgoing()
        let known = Set(messages.map(\.id))
        let undelivered = messages.filter { !$0.isMine && $0.delivered_at == nil }.map(\.id)
        let read = Array(pendingRead)
        do {
            let (data, status) = try await post("api/l4r/messages", ["device": id, "delivered": undelivered, "read": read])
            if status == 404 { online = true; access = .pending; memberName = ""; messages = []; save(); return }
            guard (200..<300).contains(status) else { online = status != 0; return }
            online = true
            let inbox = try JSONDecoder().decode(Inbox.self, from: data)
            pendingRead.subtract(read)
            let wasStaff = access == .staff
            access = inbox.staff ? .staff : .rider
            memberName = inbox.name ?? ""
            guard inbox.staff else { messages = []; save(); return }
            if !wasStaff { requestNotificationPermission() }
            role = inbox.role ?? ""
            quick = inbox.quick ?? []
            let newKey = inbox.race_key ?? ""
            // Otra carrera: el histórico que se ve es el de la nueva.
            if newKey != raceKey { raceKey = newKey }
            let fresh = inbox.messages.filter { !known.contains($0.id) && !$0.isMine }
            messages = inbox.messages
            if isViewing { markAllRead() }
            // Al abrir la app por primera vez no se avisa de mensajes antiguos.
            if let latest = fresh.last, hasSynced || !known.isEmpty { announce(latest, count: fresh.count) }
            hasSynced = true
            save()
        } catch {
            online = false
        }
    }

    // MARK: - Avisos

    private func announce(_ message: Message, count: Int) {
        let text = message.kind == "voice" && message.text.isEmpty ? "Mensaje de voz" : message.text
        if UIApplication.shared.applicationState == .active {
            if !isViewing { banner = message }
            AudioServicesPlayAlertSound(SystemSoundID(1007))
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        } else {
            let content = UNMutableNotificationContent()
            content.title = message.author.map { "\($0)" } ?? "Dirección del equipo"
            content.body = count > 1 ? "\(text) (+\(count - 1) más)" : text
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: message.id, content: content, trigger: nil))
        }
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    // MARK: - Guardado en el teléfono (sin cobertura)

    private struct Saved: Codable { var messages: [Message]; var outgoing: [Outgoing]; var access: Access?; var name: String?; var role: String; var quick: [String] }

    private func save() {
        let saved = Saved(messages: Array(messages.suffix(500)), outgoing: outgoing, access: access, name: memberName, role: role, quick: quick)
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: storeKey) }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storeKey), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        messages = saved.messages; outgoing = saved.outgoing; access = saved.access ?? .unknown; memberName = saved.name ?? ""; role = saved.role; quick = saved.quick
    }
}

extension ISO8601DateFormatter {
    static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}
