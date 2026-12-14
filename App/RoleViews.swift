import SwiftUI
import UIKit

// MARK: - Sin dar de alta

/// Hasta que el administrador da de alta el dispositivo solo se ve su
/// identificador, para copiarlo o enviarlo. Al registrarlo cambia solo.
struct PendingView: View {
    @EnvironmentObject private var tracking: TrackingModel
    @ObservedObject var inbox: StaffInbox
    @State private var copied = false
    @State private var sharing = false

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 30)
                ZStack {
                    RoundedRectangle(cornerRadius: 22).fill(Color.l4rNavy).frame(width: 76, height: 76)
                    Image(systemName: "mappin.and.ellipse").font(.system(size: 34, weight: .bold)).foregroundColor(.white)
                }
                .accessibilityHidden(true)
                VStack(spacing: 6) {
                    Text("Location4Race").font(.system(size: 26, weight: .heavy))
                    Text("Pendiente de alta").font(.system(size: 17, weight: .semibold)).foregroundColor(.l4rAmber)
                }
                VStack(spacing: 14) {
                    Text("Tu identificador").font(.caption.weight(.bold)).foregroundColor(.l4rMuted)
                    if tracking.deviceID.isEmpty {
                        ProgressView()
                    } else {
                        Text(tracking.deviceID)
                            .font(.system(size: 19, weight: .bold, design: .monospaced))
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)
                            .minimumScaleFactor(0.6)
                    }
                    HStack(spacing: 10) {
                        Button {
                            UIPasteboard.general.string = tracking.deviceID
                            copied = true
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                        } label: {
                            Label(copied ? "Copiado" : "Copiar", systemImage: copied ? "checkmark" : "doc.on.doc")
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .foregroundColor(.white)
                                .background(RoundedRectangle(cornerRadius: 14).fill(Color.l4rNavy))
                        }
                        Button { sharing = true } label: {
                            Label("Enviar", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .foregroundColor(.l4rNavy)
                                .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.l4rLine))
                        }
                    }
                    .font(.system(size: 16, weight: .bold))
                    .disabled(tracking.deviceID.isEmpty)
                }
                .padding(20)
                .background(RoundedRectangle(cornerRadius: 22).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.l4rLine))

                Text("Entrega este identificador al administrador del equipo para que te dé de alta en Track4Race como corredor/a o como staff.")
                    .font(.subheadline).foregroundColor(.l4rMuted).multilineTextAlignment(.center)

                HStack(spacing: 8) {
                    if inbox.online {
                        ProgressView().scaleEffect(0.8)
                        Text("Comprobando… la pantalla cambiará sola al darte de alta")
                    } else {
                        Image(systemName: "wifi.slash")
                        Text("Sin conexión: se comprobará al recuperarla")
                    }
                }
                .font(.caption).foregroundColor(.l4rMuted)
                Link("Política de privacidad", destination: URL(string: "https://track4race.com/privacy.html")!)
                    .font(.footnote).foregroundColor(.l4rNavy)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 28)
        }
        .foregroundColor(.l4rInk)
        .background(Color.l4rGround.ignoresSafeArea())
        .refreshable { inbox.refreshNow() }
        .sheet(isPresented: $sharing) {
            ShareSheet(items: ["Identificador de Location4Race: \(tracking.deviceID)"])
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Staff: antes de salir

/// Staff sin sensores: quién es, los mensajes con la dirección y el botón para
/// que la dirección le vea en el mapa.
struct StaffHomeView: View {
    @EnvironmentObject private var tracking: TrackingModel
    @ObservedObject var inbox: StaffInbox
    let openMessages: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12).fill(Color.l4rNavy).frame(width: 38, height: 38)
                            Image(systemName: "mappin.and.ellipse").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                        }
                        .accessibilityHidden(true)
                        Text("Location4Race").font(.system(size: 18, weight: .heavy))
                    }
                    Spacer()
                    Text("STAFF").font(.system(size: 12, weight: .heavy)).foregroundColor(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5).background(Capsule().fill(Color.l4rRed))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(inbox.memberName.isEmpty ? "Miembro del staff" : inbox.memberName).font(.system(size: 22, weight: .heavy))
                    if !inbox.role.isEmpty { Text(inbox.role).font(.subheadline).foregroundColor(.l4rMuted) }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 20).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.l4rLine))

                StaffMessagesButton(inbox: inbox, open: openMessages)

                if let last = inbox.messages.last(where: { !$0.isMine }) {
                    LastDirectorMessage(inbox: inbox, message: last, large: false)
                }

                VStack(alignment: .leading, spacing: 8) {
                    checkRow(gpsOK ? "checkmark.circle.fill" : "exclamationmark.circle.fill", "GPS «Siempre»", gpsOK)
                    checkRow(inbox.online ? "checkmark.circle.fill" : "exclamationmark.circle.fill", inbox.online ? "Conectado con Track4Race" : "Sin cobertura", inbox.online)
                }
                .foregroundColor(.white)
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 20).fill(Color.l4rNavy))
                .onTapGesture {
                    if !gpsOK, tracking.locationPermission != .notDetermined, let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }

                Button(action: tracking.toggleTracking) {
                    Label("Iniciar seguimiento", systemImage: "play.fill")
                        .font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .background(RoundedRectangle(cornerRadius: 18).fill(Color.l4rNavy))
                }
                .disabled(!tracking.isConfigured || tracking.deviceID.isEmpty)
                .opacity(!tracking.isConfigured || tracking.deviceID.isEmpty ? 0.5 : 1)
                Text("Al iniciarlo, la dirección te ve en el mapa de Track4Race.")
                    .font(.caption).foregroundColor(.l4rMuted).frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 28)
        }
        .foregroundColor(.l4rInk)
        .background(Color.l4rGround.ignoresSafeArea())
        .refreshable { inbox.refreshNow() }
    }

    private var gpsOK: Bool { tracking.locationPermission == .authorizedAlways }

    private func checkRow(_ symbol: String, _ title: String, _ ok: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundColor(ok ? Color(red: 0.55, green: 0.9, blue: 0.7) : Color(red: 1, green: 0.75, blue: 0.4))
            Text(title).font(.system(size: 15, weight: .semibold))
        }
    }
}

// MARK: - Staff: en carrera

/// En carrera manda la comunicación: el último mensaje en grande, respuestas
/// rápidas a un toque y la conversación completa.
struct StaffRaceView: View {
    @EnvironmentObject private var tracking: TrackingModel
    @ObservedObject var inbox: StaffInbox
    let openMessages: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            ScrollView {
                VStack(spacing: 14) {
                    HStack {
                        Text("● EN DIRECTO").font(.system(size: 13, weight: .heavy)).foregroundColor(.l4rGreen)
                            .padding(.horizontal, 12).padding(.vertical, 7).background(Capsule().fill(Color.l4rGreenSoft))
                        Spacer()
                        Text(elapsed(at: context.date)).font(.system(size: 22, weight: .heavy)).monospacedDigit()
                    }

                    if let last = inbox.messages.last(where: { !$0.isMine }) {
                        LastDirectorMessage(inbox: inbox, message: last, large: true)
                    } else {
                        Text("Aquí verás lo que te escriba la dirección.")
                            .font(.subheadline).foregroundColor(.l4rMuted)
                            .frame(maxWidth: .infinity, minHeight: 80)
                            .background(RoundedRectangle(cornerRadius: 20).fill(Color.white))
                    }

                    HoldToTalkButton(inbox: inbox, large: true)

                    if !inbox.quick.isEmpty {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(inbox.quick, id: \.self) { phrase in
                                Button {
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    inbox.send(phrase, kind: "quick")
                                } label: {
                                    Text(phrase).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                                        .multilineTextAlignment(.center)
                                        .frame(maxWidth: .infinity, minHeight: 50)
                                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.l4rRed))
                                }
                            }
                        }
                    }

                    StaffMessagesButton(inbox: inbox, open: openMessages)

                    VStack(spacing: 0) {
                        row("mappin.and.ellipse", "Posición enviada", lastSent(at: context.date))
                        Divider()
                        row("antenna.radiowaves.left.and.right", "Cobertura",
                            tracking.pendingCount > 1 || !inbox.online ? ("Sin cobertura", .l4rAmber) : ("Al día", .l4rGreen))
                    }
                    .padding(.horizontal, 14)
                    .background(RoundedRectangle(cornerRadius: 18).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.l4rLine))

                    HoldToStopButton(action: tracking.stopTracking).padding(.top, 6)
                }
                .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 20)
            }
        }
        .foregroundColor(.l4rInk)
        .background(Color.l4rGround.ignoresSafeArea())
    }

    private func elapsed(at now: Date) -> String {
        guard let start = tracking.activityStart else { return "0:00:00" }
        let s = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }

    private func lastSent(at now: Date) -> (String, Color) {
        guard let last = tracking.lastReport else { return ("Buscando GPS…", .l4rAmber) }
        let ago = max(0, Int(now.timeIntervalSince(last)))
        return (ago < 60 ? "hace \(ago) s" : "hace \(ago / 60) min", ago <= 15 ? .l4rGreen : .l4rAmber)
    }

    private func row(_ symbol: String, _ title: String, _ value: (String, Color)) -> some View {
        HStack {
            Label(title, systemImage: symbol).font(.system(size: 14))
            Spacer()
            Text(value.0).font(.system(size: 14, weight: .bold)).foregroundColor(value.1)
        }
        .padding(.vertical, 11)
    }
}

/// El último mensaje de la dirección, con su audio si es de voz.
struct LastDirectorMessage: View {
    @ObservedObject var inbox: StaffInbox
    let message: StaffInbox.Message
    let large: Bool
    @StateObject private var player = VoicePlayback()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(message.author ?? "Dirección").font(.caption.weight(.bold)).foregroundColor(.l4rMuted)
                Spacer()
                Text(message.date, style: .time).font(.caption).foregroundColor(.l4rMuted)
            }
            if !message.text.isEmpty {
                Text(message.text).font(.system(size: large ? 26 : 18, weight: .heavy)).foregroundColor(.l4rInk)
            }
            if message.kind == "voice", let url = inbox.audioURL(for: message) {
                Button { player.toggle(url) } label: {
                    Label(player.playing == url ? "Parar" : "Escuchar mensaje de voz", systemImage: player.playing == url ? "stop.circle.fill" : "play.circle.fill")
                        .font(.system(size: large ? 19 : 16, weight: .bold)).foregroundColor(.l4rRed)
                }
            }
        }
        .padding(large ? 18 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(message.read_at == nil ? Color.l4rRed : Color.l4rLine, lineWidth: message.read_at == nil ? 2 : 1))
        .onDisappear { player.stop() }
    }
}
