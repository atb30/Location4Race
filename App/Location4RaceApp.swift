import SwiftUI
import UIKit

@main
struct Location4RaceApp: App {
    @StateObject private var tracking = TrackingModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(tracking)
                // Con la app abierta: comprobar órdenes de sensores de Track4Race.
                .task {
                    while !Task.isCancelled {
                        tracking.remote.tick()
                        tracking.flushPending()
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                    }
                }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var tracking: TrackingModel

    var body: some View {
        NavigationView {
            ScrollView {
            VStack(spacing: 24) {
                ZStack {
                    Image(systemName: "mappin.circle.fill")
                        .font(.system(size: 76))
                        .foregroundStyle(.blue)
                    Image(systemName: "bicycle")
                        .font(.system(size: 25, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(y: -4)
                }
                VStack(spacing: 6) {
                    Text("Location4Race").font(.largeTitle.bold())
                    Text("Localización para Track4Race").foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("IDENTIFICADOR DEL DISPOSITIVO").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(tracking.deviceID.isEmpty ? "—" : tracking.deviceID)
                        .font(.system(.body, design: .monospaced).weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .textSelection(.enabled)
                    Button {
                        UIPasteboard.general.string = tracking.deviceID
                    } label: {
                        Label("Copiar identificador", systemImage: "doc.on.doc")
                    }
                    .disabled(tracking.deviceID.isEmpty)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))

                VStack(spacing: 8) {
                    Label(tracking.message, systemImage: tracking.isTracking ? "location.fill" : "pause.circle")
                        .font(.callout)
                        .multilineTextAlignment(.center)
                    if let lastReport = tracking.lastReport {
                        Text("Último envío: \(lastReport.formatted(date: .omitted, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Button(action: tracking.toggleTracking) {
                    Label(tracking.isTracking ? "Detener seguimiento" : "Iniciar seguimiento", systemImage: tracking.isTracking ? "stop.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!tracking.isConfigured || tracking.deviceID.isEmpty)

                NavigationLink {
                    CyclingSensorsView(sensors: tracking.sensors, remote: tracking.remote)
                } label: {
                    Label("Sensores Bluetooth", systemImage: "sensor.tag.radiowaves.forward")
                }

                VStack(spacing: 6) {
                    Text("Entrega este identificador al administrador. Solo podrá aparecer en Track4Race cuando se autorice y se asocie a un corredor.")
                    Text("El seguimiento continúa en segundo plano y con la pantalla bloqueada. Si fuerzas el cierre de la app, ábrela de nuevo para reanudarlo.")
                    Link("Política de privacidad", destination: URL(string: "https://track4race.com/privacy.html")!)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            }
            .padding()
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationViewStyle(.stack)
    }
}
