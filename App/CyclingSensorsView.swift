import SwiftUI

struct CyclingSensorsView: View {
    @ObservedObject var sensors: CyclingSensors

    var body: some View {
        List {
            Section("Lecturas") {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let values = sensors.telemetry(at: context.date)
                    LabeledContent("Pulso", value: formatted(values.heartRate, unit: "lpm"))
                    LabeledContent("Cadencia", value: formatted(values.cadence, unit: "rpm"))
                    LabeledContent("Potencia", value: formatted(values.power, unit: "W"))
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
                Text("Activa el sensor pedaleando o colocándote la banda. Al conectarlo, se enviarán sus lecturas a Traccar junto al GPS durante el seguimiento en marcha. Puedes dejar de compartirlas olvidando el sensor.")
            }
            DisclosureGroup("Compatibilidad y conexión") {
                LabeledContent("Favero Assioma DUO o DUO-Shi") {
                    Text("Usa el canal Bluetooth unificado y conecta un solo sensor para recibir la potencia total.")
                }
                LabeledContent("Garmin Rally 110/210") {
                    Text("Permite las conexiones abiertas desde Garmin Connect.")
                }
                LabeledContent("Shimano FC-R9200-P y FC-R8100-P") {
                    Text("Selecciona el modo Cycling Power en E-TUBE PROJECT Cyclist.")
                }
                LabeledContent("Garmin HRM 200 y HRM 600") {
                    Text("Selecciona el modo de conexión abierto en la banda.")
                }
                Text("También puedes buscar potenciómetros Magene P505/P515 y cintas Bluetooth como Polar H10, Garmin HRM-Dual, Wahoo TRACKR o Magene H603. Si el sensor está ocupado, libéralo en el ciclocomputador o en la otra app.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Sensores Bluetooth")
        .onDisappear { sensors.stopScan() }
    }

    private func formatted(_ value: Int?, unit: String) -> String {
        value.map { "\($0) \(unit)" } ?? "—"
    }
}
