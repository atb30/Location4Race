import SwiftUI

struct CyclingSensorsView: View {
    @ObservedObject var sensors: CyclingSensors
    @ObservedObject var remote: RemoteSensorControl

    var body: some View {
        List {
            if let notice = remote.notice {
                Section {
                    Label(notice, systemImage: "antenna.radiowaves.left.and.right")
                        .font(.callout)
                }
            }
            Section("Lecturas") {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let values = sensors.telemetry(at: context.date)
                    measurement("Pulso", value: values.heartRate, unit: "lpm")
                    measurement("Cadencia", value: values.cadence, unit: "rpm")
                    measurement("Potencia", value: values.power, unit: "W")
                }
            }
            Section {
                Button(sensors.isScanning ? "Detener búsqueda" : "Buscar sensores") {
                    sensors.isScanning ? sensors.stopScan() : sensors.startScan()
                }
                Text(sensors.status).foregroundStyle(.secondary)
                ForEach(sensors.names.keys.sorted { $0.uuidString < $1.uuidString }, id: \.self) { id in
                    if sensors.selected.contains(id) {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(sensors.names[id] ?? "Sensor Bluetooth")
                                Text(sensors.connected.contains(id) ? "Conectado" : "Esperando conexión")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !sensors.connected.contains(id) {
                                Button("Reintentar") { sensors.connect(id) }
                                    .buttonStyle(.borderless)
                            }
                            Button("Olvidar", role: .destructive) { sensors.forget(id) }
                                .buttonStyle(.borderless)
                        }
                    } else {
                        Button("Conectar · \(sensors.names[id] ?? "Sensor Bluetooth")") { sensors.connect(id) }
                    }
                }
            } header: {
                Text("Sensores")
            } footer: {
                Text("Activa el sensor pedaleando o colocándote la banda. Al conectarlo, se enviarán sus lecturas a Traccar junto al GPS durante el seguimiento en marcha. Puedes dejar de compartirlas olvidando el sensor. Tu equipo también puede buscar y conectar tus sensores desde Track4Race.")
            }
            DisclosureGroup("Compatibilidad y conexión") {
                pairingTip("Favero Assioma DUO o DUO-Shi", "Usa el canal Bluetooth unificado y conecta un solo sensor para recibir la potencia total.")
                pairingTip("Garmin Rally 110/210", "Permite las conexiones abiertas desde Garmin Connect.")
                pairingTip("Shimano FC-R9200-P y FC-R8100-P", "Selecciona el modo Cycling Power en E-TUBE PROJECT Cyclist.")
                pairingTip("Garmin HRM 200 y HRM 600", "Selecciona el modo de conexión abierto en la banda.")
                Text("También puedes buscar potenciómetros Magene P505/P515 y cintas Bluetooth como Polar H10, Garmin HRM-Dual, Wahoo TRACKR o Magene H603. Si el sensor está ocupado, libéralo en el ciclocomputador o en la otra app.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Sensores Bluetooth")
        .onDisappear { if remote.notice == nil { sensors.stopScan() } }

    }

    private func measurement(_ title: String, value: Int?, unit: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value.map { "\($0) \(unit)" } ?? "—").foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func pairingTip(_ title: String, _ details: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(details).font(.footnote).foregroundStyle(.secondary)
        }
    }
}
