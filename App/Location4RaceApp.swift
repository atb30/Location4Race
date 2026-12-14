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
                        tracking.inbox.tick()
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
        RoleContent(inbox: tracking.inbox).preferredColorScheme(.light)
    }
}

/// Cada dispositivo ve lo suyo: solo su identificador hasta que lo dan de alta,
/// y después las pantallas de corredor/a o de staff.
struct RoleContent: View {
    @EnvironmentObject private var tracking: TrackingModel
    @ObservedObject var inbox: StaffInbox
    @State private var showMessages = false

    var body: some View {
        Group {
            if inbox.access == .staff {
                if tracking.isTracking {
                    StaffRaceView(inbox: inbox) { showMessages = true }
                } else {
                    StaffHomeView(inbox: inbox) { showMessages = true }
                }
            } else if tracking.isTracking || inbox.access == .rider {
                if tracking.isTracking {
                    RaceView(sensors: tracking.sensors)
                } else {
                    HomeView(sensors: tracking.sensors, remote: tracking.remote)
                }
            } else {
                PendingView(inbox: inbox)
            }
        }
        .overlay(alignment: .top) {
            // En carrera el último mensaje ya ocupa la pantalla; antes de salir, aviso arriba.
            if inbox.access == .staff, !tracking.isTracking, !showMessages, let message = inbox.banner {
                StaffMessageBanner(message: message, open: { showMessages = true }, dismiss: { inbox.banner = nil })
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(), value: inbox.banner?.id)
        .animation(.easeInOut, value: inbox.access)
        .sheet(isPresented: $showMessages) { StaffMessagesView(inbox: inbox) }
    }
}
