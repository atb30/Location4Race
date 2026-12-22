import SwiftUI
import Location4RaceCore

/// Emparejar un tipo de sensor: busca solo los que miden eso, ordenados por
/// cercanía, y se vinculan con un toque.
struct SensorPairingView: View {
    let kind: SensorKind
    @ObservedObject var sensors: CyclingSensors
    @Environment(\.dismiss) private var dismiss
    @State private var pulse = false

    private struct Candidate: Identifiable {
        let id: UUID
        let name: String
        let rssi: Int?
        let isMine: Bool
        let isConnected: Bool
        let note: String
    }

    private var candidates: [Candidate] {
        let wanted = kind.rawValue
        // Para cadencia también sirven los potenciómetros (la mayoría la dan).
        func fits(_ id: UUID) -> Bool {
            let kinds = sensors.kinds(of: id)
            return kinds.contains(wanted) || (kind == .cadence && kinds.contains("power"))
        }
        // Pedal ya vinculado sin su pareja (para señalar el otro pedal).
        let pairedPedals = sensors.powerSensorIDs
        let lonePedal = kind == .power && pairedPedals.count == 1 ? pairedPedals.first.flatMap { sensors.names[$0] } : nil
        func sideText(_ id: UUID) -> String? {
            switch sensors.pedalSide(id) {
            case .left: return "Pedal izquierdo"
            case .right: return "Pedal derecho"
            case nil: return nil
            }
        }
        func note(_ id: UUID, mine: Bool, connected: Bool) -> String {
            let kinds = sensors.kinds(of: id)
            if kind == .power, let side = sideText(id) {
                if mine { return "\(side) · " + (connected ? "conectado" : "esperando conexión") }
                if let lone = lonePedal, PedalPower.partnerIndex(of: lone, in: [sensors.names[id] ?? ""]) != nil {
                    return "\(side) · vincúlalo para sumar los dos pedales"
                }
            }
            if mine {
                if kind == .cadence && kinds.contains("power") && !kinds.contains("cadence") { return "Vinculado como potenciómetro · comprobando cadencia" }
                return connected ? "Vinculado y conectado" : "Vinculado · esperando conexión"
            }
            if kind == .cadence && kinds.contains("power") { return "Potenciómetro · también suele dar cadencia" }
            return "Libre"
        }
        let now = Date()
        let mine = sensors.selected.filter(fits).map { id in
            Candidate(id: id, name: sensors.names[id] ?? "Sensor Bluetooth", rssi: sensors.discovered[id]?.rssi, isMine: true,
                      isConnected: sensors.connected.contains(id), note: note(id, mine: true, connected: sensors.connected.contains(id)))
        }
        let nearby = sensors.discovered
            .filter { !sensors.selected.contains($0.key) && now.timeIntervalSince($0.value.seen) < 60 && fits($0.key) }
            .sorted { $0.value.rssi > $1.value.rssi }
            .map { entry in
                Candidate(id: entry.key, name: sensors.names[entry.key] ?? "Sensor Bluetooth", rssi: entry.value.rssi, isMine: false,
                          isConnected: false, note: note(entry.key, mine: false, connected: false))
            }
        return mine.sorted { $0.name < $1.name } + nearby
    }

    private var wakeUpLowercased: String {
        guard let first = kind.wakeUp.first else { return "" }
        return String(first).lowercased() + String(kind.wakeUp.dropFirst())
    }

    private var hasOne: Bool { candidates.contains { $0.isMine } }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(kind.addTitle).font(.system(size: 26, weight: .heavy))
                        Text("Solo te mostramos sensores de \(kind.title.lowercased()), del más cercano al más lejano.")
                            .font(.subheadline).foregroundColor(.l4rMuted)
                    }
                    wakeUpCard
                    if sensors.bluetoothState != "poweredOn" && sensors.bluetoothState != "unknown" {
                        Label(sensors.status, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundColor(.l4rAmber)
                    }
                    Text("CERCA DE TI").font(.system(size: 12, weight: .bold)).foregroundColor(.l4rMuted).padding(.top, 4)
                    if candidates.isEmpty {
                        Text("Todavía no aparece ninguno. \(wakeUpLowercased) y espera unos segundos.")
                            .font(.callout).foregroundColor(.l4rMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                            .background(RoundedRectangle(cornerRadius: 18).fill(Color.white))
                    }
                    ForEach(candidates) { row($0) }
                    tips
                }
                .padding(20)
            }
            .background(Color.l4rGround.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                Button { dismiss() } label: {
                    Text(hasOne ? "Hecho" : "Ahora no")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(hasOne ? .white : .l4rNavy)
                        .frame(maxWidth: .infinity, minHeight: 58)
                        .background(RoundedRectangle(cornerRadius: 18).fill(hasOne ? Color.l4rNavy : Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(hasOne ? Color.clear : Color.l4rLine, lineWidth: 1.5))
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(Color.l4rGround.opacity(0.96))
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }.foregroundColor(.l4rNavy)
                }
            }
        }
        .navigationViewStyle(.stack)
        .onAppear { sensors.startScan(); pulse = true }
        .onDisappear { sensors.stopScan() }
    }

    private var wakeUpCard: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Color.l4rNavy.opacity(0.35))
                    .frame(width: 56, height: 56)
                    .scaleEffect(pulse ? 1.25 : 0.6)
                    .opacity(pulse ? 0 : 0.8)
                    .animation(.easeOut(duration: 1.6).repeatForever(autoreverses: false), value: pulse)
                Circle().fill(Color.l4rNavy).frame(width: 40, height: 40)
                Image(systemName: kind.symbol).font(.system(size: 17, weight: .bold)).foregroundColor(.white)
            }
            .frame(width: 56, height: 56)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.wakeUp).font(.system(size: 15, weight: .bold))
                Text(sensors.isScanning ? "Así el sensor se despierta y aparece aquí. Buscando…" : "Así el sensor se despierta y aparece aquí.")
                    .font(.caption).foregroundColor(.l4rMuted)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.l4rLine))
    }

    private func row(_ item: Candidate) -> some View {
        HStack(spacing: 12) {
            if let rssi = item.rssi { SignalBars(rssi: rssi) } else { Color.clear.frame(width: 22, height: 21) }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 15, weight: .bold)).lineLimit(1)
                Text(item.note).font(.caption).foregroundColor(item.isMine && !item.isConnected ? .l4rAmber : .l4rMuted)
            }
            Spacer(minLength: 8)
            if item.isMine {
                HStack(spacing: 6) {
                    if item.isConnected {
                        Label("Listo", systemImage: "checkmark")
                            .font(.system(size: 13, weight: .bold)).foregroundColor(.l4rGreen)
                            .padding(.horizontal, 10).frame(height: 36)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.l4rGreenSoft))
                    } else {
                        Button("Reintentar") { sensors.connect(item.id) }
                            .font(.system(size: 13, weight: .bold)).foregroundColor(.l4rNavy)
                            .padding(.horizontal, 10).frame(height: 36)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.l4rNavySoft))
                    }
                    Button { sensors.forget(item.id) } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundColor(.l4rRed)
                            .frame(width: 36, height: 36)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.l4rRedSoft))
                    }
                    .accessibilityLabel("Quitar \(item.name)")
                }
            } else {
                Button("Vincular") { sensors.connect(item.id) }
                    .font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                    .padding(.horizontal, 16).frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.l4rNavy))
            }
        }
        .padding(.vertical, 12).padding(.leading, 14).padding(.trailing, 12)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(item.isMine && item.isConnected ? Color.l4rGreen : Color.l4rLine,
                                                           lineWidth: item.isMine && item.isConnected ? 2 : 1))
    }

    private var tips: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                Text("Si está conectado al Garmin u otra app, desconéctalo allí y vuelve a esta pantalla.")
                    .font(.footnote).foregroundColor(.l4rMuted)
                ForEach(kind.tips, id: \.0) { tip in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tip.0).font(.subheadline.weight(.semibold))
                        Text(tip.1).font(.footnote).foregroundColor(.l4rMuted)
                    }
                }
            }
            .padding(.top, 8)
        } label: {
            Text("¿No aparece tu sensor?").font(.system(size: 14, weight: .bold)).foregroundColor(.l4rNavy)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.l4rLine))
    }
}
