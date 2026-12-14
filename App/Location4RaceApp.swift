import SwiftUI
import UIKit

@main
struct Location4RaceApp: App {
    @StateObject private var tracking = TrackingModel()

    var body: some Scene {
        WindowGroup {
            Group {
                if ProcessInfo.processInfo.arguments.contains("-docsSensors") {
                    NavigationView {
                        CyclingSensorsView(sensors: tracking.sensors, remote: tracking.remote)
                    }
                    .navigationViewStyle(.stack)
                } else {
                    ContentView()
                }
            }
                .environmentObject(tracking)
                .onAppear {
                    let args = ProcessInfo.processInfo.arguments
                    if args.contains("-docsDemo") { tracking.sensors.docsDemo() }
                    if args.contains("-docsTracking") { tracking.docsDemoTracking() }
                }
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

/// Inicio o pantalla de carrera según haya seguimiento en marcha.
struct ContentView: View {
    @EnvironmentObject private var tracking: TrackingModel

    var body: some View {
        Group {
            if tracking.isTracking {
                RaceView(sensors: tracking.sensors)
            } else {
                HomeView(sensors: tracking.sensors, remote: tracking.remote)
            }
        }
        .preferredColorScheme(.light)
    }
}
