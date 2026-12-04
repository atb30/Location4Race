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
        }
        .navigationTitle("Sensores Bluetooth")
        .onDisappear { sensors.stopScan() }
    }

    private func formatted(_ value: Int?, unit: String) -> String {
        value.map { "\($0) \(unit)" } ?? "—"
    }
}
