import CoreLocation
import SwiftUI
import UIKit

/// Pantalla de inicio: identificador, lista de comprobación, los tres huecos
/// de sensor (pulso, potencia, cadencia) y el botón de iniciar.
struct HomeView: View {
    @EnvironmentObject private var tracking: TrackingModel
    @ObservedObject var sensors: CyclingSensors
    @ObservedObject var remote: RemoteSensorControl
    @State private var pairing: SensorKind?
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                readiness
                HStack(alignment: .firstTextBaseline) {
                    Text("Mis sensores").font(.system(size: 17, weight: .heavy))
                    Spacer()
                    Text("Toca un hueco para emparejar").font(.caption).foregroundColor(.l4rMuted)
                }
                .padding(.top, 4)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let values = sensors.telemetry(at: context.date)
                    VStack(spacing: 10) {
                        ForEach(SensorKind.allCases) { kind in
                            SensorSlot(kind: kind, slot: slot(for: kind), value: kind.value(in: values)) { pairing = kind }
                        }
                    }
                }
                startButton
                footer
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(Color.l4rGround.ignoresSafeArea())
        .sheet(item: $pairing) { kind in
            SensorPairingView(kind: kind, sensors: sensors)
        }
    }

    // MARK: Cabecera

    private var header: some View {
        HStack {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Color.l4rNavy).frame(width: 38, height: 38)
                    Image(systemName: "mappin.and.ellipse").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Location4Race").font(.system(size: 18, weight: .heavy))
                    Text("para Track4Race").font(.caption).foregroundColor(.l4rMuted)
                }
            }
            Spacer()
            Button {
                UIPasteboard.general.string = tracking.deviceID
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            } label: {
                HStack(spacing: 6) {
                    Text(copied ? "Copiado" : shortID)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 12, weight: .semibold))
                }
                .foregroundColor(.l4rNavy)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(Capsule().fill(Color.white))
                .overlay(Capsule().stroke(Color.l4rLine))
            }
            .disabled(tracking.deviceID.isEmpty)
            .accessibilityLabel("Copiar identificador \(tracking.deviceID)")
        }
    }

    /// L4R-0123…CDEF: el completo se copia al tocar.
    private var shortID: String {
        let id = tracking.deviceID
        guard id.count > 16 else { return id.isEmpty ? "—" : id }
        return "\(id.prefix(8))…\(id.suffix(4))"
    }

    // MARK: Lista de comprobación

    private struct Check: Identifiable {
        let id: String
        let label: String
        let state: Bool?   // nil = todavía no se sabe
        var action: (() -> Void)?
    }

    private var checks: [Check] {
        let settings = { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
        let gpsOK = tracking.locationPermission == .authorizedAlways
        let bluetooth: Bool? = sensors.bluetoothState == "poweredOn" ? true
            : ["poweredOff", "unauthorized", "unsupported"].contains(sensors.bluetoothState) ? false : nil
        let covered = SensorKind.allCases.filter { slot(for: $0).isConnected }.count
        return [
            Check(id: "auth", label: remote.isAuthorized == false ? "Sin autorizar" : "Autorizado", state: remote.isAuthorized),
            Check(id: "gps", label: "GPS «Siempre»", state: tracking.locationPermission == .notDetermined ? nil : gpsOK,
                  action: gpsOK || tracking.locationPermission == .notDetermined ? nil : settings),
            Check(id: "bt", label: "Bluetooth", state: bluetooth, action: bluetooth == false ? settings : nil),
            Check(id: "sensors", label: "Sensores \(covered)/3", state: covered > 0 ? true : nil),
        ]
    }

    private var readiness: some View {
        let list = checks
        let done = list.filter { $0.state == true }.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(done == list.count ? "Listo para salir" : "Casi listo para salir")
                    .font(.system(size: 20, weight: .heavy))
                Spacer()
                Text("\(done) de \(list.count)")
                    .font(.system(size: 12, weight: .bold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
            }
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 8) {
                ForEach(list) { check in
                    // Solo es botón si lleva a Ajustes (un botón desactivado se vería apagado).
                    if let action = check.action {
                        Button(action: action) { checkLabel(check, link: true) }.buttonStyle(.plain)
                    } else {
                        checkLabel(check, link: false)
                    }
                }
            }
            if remote.isAuthorized == false {
                Text("Entrega el identificador al administrador para que lo autorice en Track4Race.")
                    .font(.caption).opacity(0.9)
            }
        }
        .foregroundColor(.white)
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 22).fill(Color.l4rNavy))
    }

    private func checkLabel(_ check: Check, link: Bool) -> some View {
        HStack(spacing: 8) {
            checkMark(check.state)
            Text(check.label).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            if link {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).opacity(0.7)
            }
        }
    }

    @ViewBuilder
    private func checkMark(_ state: Bool?) -> some View {
        switch state {
        case true?:
            Image(systemName: "checkmark").font(.system(size: 11, weight: .black))
                .frame(width: 20, height: 20).background(Circle().fill(Color(red: 63 / 255, green: 179 / 255, blue: 127 / 255)))
        case false?:
            Image(systemName: "exclamationmark").font(.system(size: 11, weight: .black))
                .frame(width: 20, height: 20).background(Circle().fill(Color(red: 245 / 255, green: 181 / 255, blue: 71 / 255)))
                .foregroundColor(.l4rInk)
        case nil:
            Circle().stroke(Color(red: 245 / 255, green: 181 / 255, blue: 71 / 255), lineWidth: 2).frame(width: 20, height: 20)
        }
    }

    // MARK: Huecos de sensor

    struct Slot {
        var name: String?
        var isConnected = false
        var isWaiting = false
        var viaOther: String?   // cadencia que da el potenciómetro
    }

    private func slot(for kind: SensorKind) -> Slot {
        // Pedales dobles: un solo hueco de potencia con los dos pedales.
        if kind == .power, sensors.powerSensorIDs.count == 2 {
            let pedals = sensors.powerSensorIDs
            let up = pedals.filter { sensors.connected.contains($0) }.count
            return Slot(name: up == 2 ? "2 pedales" : "\(up) de 2 pedales", isConnected: up == 2, isWaiting: up < 2)
        }
        let mine = sensors.selected.filter { sensors.kinds(of: $0).contains(kind.rawValue) }
        // Primero uno conectado; para cadencia, mejor un sensor propio que el potenciómetro.
        let ordered = mine.sorted { a, b in
            let ca = sensors.connected.contains(a), cb = sensors.connected.contains(b)
            if ca != cb { return ca }
            if kind == .cadence { return !sensors.kinds(of: a).contains("power") && sensors.kinds(of: b).contains("power") }
            return a.uuidString < b.uuidString
        }
        guard let id = ordered.first else { return Slot() }
        let connected = sensors.connected.contains(id)
        let viaPowerMeter = kind == .cadence && sensors.kinds(of: id).contains("power")
        return Slot(name: sensors.names[id] ?? "Sensor Bluetooth", isConnected: connected, isWaiting: !connected,
                    viaOther: viaPowerMeter ? sensors.names[id] : nil)
    }

    // MARK: Iniciar

    private var startButton: some View {
        VStack(spacing: 8) {
            Button(action: tracking.toggleTracking) {
                HStack(spacing: 10) {
                    Image(systemName: "play.fill")
                    Text("Iniciar seguimiento")
                }
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(RoundedRectangle(cornerRadius: 18).fill(Color.l4rNavy))
                .shadow(color: Color.l4rNavy.opacity(0.25), radius: 10, y: 6)
            }
            .disabled(!tracking.isConfigured || tracking.deviceID.isEmpty)
            .opacity(!tracking.isConfigured || tracking.deviceID.isEmpty ? 0.5 : 1)
            Text(statusLine).font(.caption).foregroundColor(.l4rMuted).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(.top, 8)
    }

    private var statusLine: String {
        if tracking.pendingCount > 0 { return "\(tracking.message) · \(tracking.pendingCount) posiciones por enviar" }
        if ["Listo para iniciar", "Seguimiento detenido", "Seguimiento detenido · todo enviado"].contains(tracking.message) {
            return "Posición cada 2 s · sigue con la pantalla bloqueada"
        }
        return tracking.message
    }

    private var footer: some View {
        VStack(spacing: 6) {
            Text("El seguimiento continúa en segundo plano y con la pantalla bloqueada. Si fuerzas el cierre de la app, ábrela de nuevo para reanudarlo.")
            Link("Política de privacidad", destination: URL(string: "https://track4race.com/privacy.html")!)
                .foregroundColor(.l4rNavy)
        }
        .font(.footnote)
        .foregroundColor(.l4rMuted)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }
}

/// Un hueco: sensor conectado con su lectura, o botón para añadir.
struct SensorSlot: View {
    let kind: SensorKind
    let slot: HomeView.Slot
    let value: Int?
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(slot.name == nil ? Color.l4rNavy : kind.soft).frame(width: 46, height: 46)
                    Image(systemName: slot.name == nil ? "plus" : kind.symbol)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(slot.name == nil ? .white : kind.tint)
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(slot.name == nil ? kind.addTitle : kind.title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(slot.name == nil ? .l4rNavy : .l4rInk)
                    subtitle.font(.caption).lineLimit(1)
                }
                Spacer(minLength: 8)
                if slot.name != nil {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(value.map(String.init) ?? "—").font(.system(size: 22, weight: .heavy)).monospacedDigit().foregroundColor(.l4rInk)
                        Text(kind.unit).font(.system(size: 11)).foregroundColor(.l4rMuted)
                    }
                } else {
                    Image(systemName: "chevron.right").font(.system(size: 15, weight: .bold)).foregroundColor(.l4rNavy)
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18)
                    .fill(slot.name == nil ? Color(red: 248 / 255, green: 250 / 255, blue: 253 / 255) : .white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .stroke(slot.name == nil ? Color(red: 159 / 255, green: 176 / 255, blue: 204 / 255) : Color.l4rLine,
                            style: StrokeStyle(lineWidth: slot.name == nil ? 2 : 1, dash: slot.name == nil ? [6, 4] : []))
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var subtitle: some View {
        if let name = slot.name {
            if let via = slot.viaOther {
                Text("Desde \(via)").foregroundColor(.l4rMuted)
            } else if slot.isConnected {
                (Text("\(name) · ").foregroundColor(.l4rMuted) + Text("Conectado").foregroundColor(.l4rGreen).bold())
            } else {
                (Text("\(name) · ").foregroundColor(.l4rMuted) + Text("Esperando conexión").foregroundColor(.l4rAmber).bold())
            }
        } else {
            Text(kind == .cadence ? "Opcional · muchos potenciómetros ya la dan" : "Toca para buscar").foregroundColor(.l4rMuted)
        }
    }
}
