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
        StaffAwareContent(inbox: tracking.inbox) {
            if tracking.isTracking {
                RaceView(sensors: tracking.sensors)
            } else {
                HomeView(sensors: tracking.sensors, remote: tracking.remote)
            }
        }
        .preferredColorScheme(.light)
    }
}

/// Para el staff: botón «Mensajes» arriba, aviso cuando escribe la dirección
/// y la conversación de la carrera.
struct StaffAwareContent<Content: View>: View {
    @ObservedObject var inbox: StaffInbox
    @ViewBuilder var content: () -> Content
    @State private var showMessages = false

    var body: some View {
        content()
            .safeAreaInset(edge: .top) {
                if inbox.isStaff == true {
                    StaffMessagesButton(inbox: inbox) { showMessages = true }
                        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 4)
                        .background(Color.l4rGround)
                }
            }
            .overlay(alignment: .top) {
                if let message = inbox.banner, !showMessages {
                    StaffMessageBanner(message: message, open: { showMessages = true }, dismiss: { inbox.banner = nil })
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.spring(), value: inbox.banner?.id)
            .sheet(isPresented: $showMessages) { StaffMessagesView(inbox: inbox) }
    }
}
