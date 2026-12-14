import AVFoundation
import SwiftUI

/// Conversación del staff con la dirección del equipo, dentro de la carrera:
/// lo que se ha hablado, respuestas rápidas y texto.
struct StaffMessagesView: View {
    @ObservedObject var inbox: StaffInbox
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @StateObject private var player = VoicePlayback()

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if !inbox.online {
                    Label("Sin cobertura: se enviará al recuperar la señal", systemImage: "wifi.slash")
                        .font(.footnote.weight(.semibold)).foregroundColor(.l4rAmber)
                        .frame(maxWidth: .infinity).padding(8).background(Color.l4rRedSoft.opacity(0.5))
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            if inbox.messages.isEmpty && inbox.outgoing.isEmpty {
                                Text("Aún no hay mensajes en esta carrera.")
                                    .font(.subheadline).foregroundColor(.l4rMuted).padding(.top, 40)
                            }
                            ForEach(inbox.messages) { message in
                                bubble(message).id(message.id)
                            }
                            ForEach(inbox.outgoing) { item in
                                pendingBubble(item).id(item.id)
                            }
                            Color.clear.frame(height: 1).id("bottom")
                        }
                        .padding(14)
                    }
                    .onAppear { proxy.scrollTo("bottom") }
                    .onChange(of: inbox.messages.count + inbox.outgoing.count) { _ in withAnimation { proxy.scrollTo("bottom") } }
                }
                composer
            }
            .background(Color.l4rGround.ignoresSafeArea())
            .navigationTitle("Mensajes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Cerrar") { dismiss() } } }
        }
        .onAppear { inbox.isViewing = true; inbox.markAllRead() }
        .onDisappear { inbox.isViewing = false; player.stop() }
    }

    private var composer: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(inbox.quick, id: \.self) { phrase in
                        Button { inbox.send(phrase, kind: "quick") } label: {
                            Text(phrase).font(.system(size: 15, weight: .bold))
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .background(Capsule().fill(Color.l4rRed)).foregroundColor(.white)
                        }
                    }
                }
                .padding(.horizontal, 14)
            }
            HStack(spacing: 8) {
                HoldToTalkButton(inbox: inbox)
                TextField("Escribe un mensaje…", text: $text)
                    .textFieldStyle(.plain).padding(.horizontal, 14).padding(.vertical, 11)
                    .background(Capsule().fill(Color.white)).overlay(Capsule().stroke(Color.l4rLine))
                    .submitLabel(.send).onSubmit(sendText)
                Button(action: sendText) {
                    Image(systemName: "paperplane.fill").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                        .frame(width: 46, height: 46).background(Circle().fill(Color.l4rNavy))
                }
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Enviar")
            }
            .padding(.horizontal, 14)
        }
        .padding(.vertical, 10)
        .background(Color.white.shadow(color: .black.opacity(0.06), radius: 6, y: -2))
    }

    private func sendText() { inbox.send(text); text = "" }

    @ViewBuilder
    private func bubble(_ message: StaffInbox.Message) -> some View {
        HStack {
            if message.isMine { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 4) {
                if !message.isMine, let author = message.author, !author.isEmpty {
                    Text(author).font(.caption2.weight(.bold)).foregroundColor(.l4rMuted)
                }
                if message.kind == "voice", let url = inbox.audioURL(for: message) {
                    Button { player.toggle(url) } label: {
                        Label(player.playing == url ? "Parar" : "Escuchar mensaje de voz\(message.audio?.duration.map { " · \(Int($0.rounded())) s" } ?? "")",
                              systemImage: player.playing == url ? "stop.circle.fill" : "play.circle.fill")
                            .font(.system(size: 16, weight: .bold))
                    }
                    .foregroundColor(message.isMine ? .white : .l4rRed)
                }
                if !message.text.isEmpty {
                    Text(message.text).font(.system(size: 17, weight: message.kind == "quick" ? .bold : .regular))
                }
                HStack(spacing: 4) {
                    Text(message.date, style: .time)
                    if message.isMine { Image(systemName: message.read_at != nil ? "checkmark.circle.fill" : "checkmark") }
                }
                .font(.caption2).opacity(0.7)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .foregroundColor(message.isMine ? .white : .l4rInk)
            .background(RoundedRectangle(cornerRadius: 18).fill(message.isMine ? Color.l4rNavy : Color.white))
            if !message.isMine { Spacer(minLength: 40) }
        }
    }

    private func pendingBubble(_ item: StaffInbox.Outgoing) -> some View {
        HStack {
            Spacer(minLength: 40)
            VStack(alignment: .trailing, spacing: 4) {
                if item.kind == "voice" {
                    Label("Mensaje de voz\(item.duration.map { " · \(Int($0.rounded())) s" } ?? "")", systemImage: "waveform")
                        .font(.system(size: 16, weight: .bold))
                } else {
                    Text(item.text).font(.system(size: 17, weight: item.kind == "quick" ? .bold : .regular))
                }
                if let error = item.error {
                    Text("No enviado: \(error)").font(.caption.weight(.bold)).foregroundColor(Color(red: 1, green: 0.85, blue: 0.85))
                    HStack(spacing: 14) {
                        Button("Reintentar") { inbox.retry(item.id) }
                        Button("Borrar") { inbox.discard(item.id) }
                    }
                    .font(.caption.weight(.heavy)).foregroundColor(.white)
                } else {
                    Label("Pendiente de enviar", systemImage: "clock").font(.caption2).opacity(0.8)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10).foregroundColor(.white)
            .background(RoundedRectangle(cornerRadius: 18).fill(item.error == nil ? Color.l4rNavy.opacity(0.55) : Color.l4rRed))
        }
    }
}

/// Aviso en pantalla cuando llega un mensaje de la dirección.
struct StaffMessageBanner: View {
    let message: StaffInbox.Message
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: message.kind == "voice" ? "waveform" : "message.fill")
                .font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                .frame(width: 42, height: 42).background(Circle().fill(Color.l4rRed))
            VStack(alignment: .leading, spacing: 2) {
                Text(message.author ?? "Dirección del equipo").font(.caption.weight(.bold)).foregroundColor(.l4rMuted)
                Text(message.kind == "voice" && message.text.isEmpty ? "Mensaje de voz" : message.text)
                    .font(.system(size: 18, weight: .heavy)).foregroundColor(.l4rInk).lineLimit(3)
                Button(action: open) { Text("Abrir y responder").font(.subheadline.weight(.bold)) }.padding(.top, 4)
            }
            Spacer(minLength: 0)
            Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundColor(.l4rMuted) }
                .accessibilityLabel("Cerrar aviso")
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20).fill(Color.white).shadow(color: .black.opacity(0.18), radius: 14, y: 6))
        .padding(.horizontal, 12)
        .onTapGesture(perform: open)
    }
}

/// Botón «Mensajes» con el número de no leídos (inicio y carrera).
struct StaffMessagesButton: View {
    @ObservedObject var inbox: StaffInbox
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 18, weight: .bold))
                Text("Mensajes con la dirección").font(.system(size: 17, weight: .heavy))
                Spacer()
                if inbox.unreadCount > 0 {
                    Text("\(inbox.unreadCount)").font(.system(size: 15, weight: .heavy)).foregroundColor(.l4rRed)
                        .padding(.horizontal, 9).padding(.vertical, 3).background(Capsule().fill(Color.white))
                }
                if inbox.outgoing.contains(where: { $0.error != nil }) {
                    Text("No enviado").font(.system(size: 13, weight: .heavy)).foregroundColor(.l4rRed)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(Color.white))
                } else if !inbox.outgoing.isEmpty {
                    Image(systemName: "clock").font(.system(size: 14, weight: .bold))
                }
            }
            .foregroundColor(.white)
            .padding(.horizontal, 18).padding(.vertical, 16)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color.l4rRed))
        }
        .accessibilityLabel(inbox.unreadCount > 0 ? "Mensajes, \(inbox.unreadCount) sin leer" : "Mensajes")
    }
}

/// Reproduce los mensajes de voz de la dirección.
@MainActor
final class VoicePlayback: ObservableObject {
    @Published private(set) var playing: URL?
    private var player: AVPlayer?
    private var observer: Any?

    func toggle(_ url: URL) {
        if playing == url { stop(); return }
        stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        let item = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: item)
        observer = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        player?.play()
        playing = url
    }

    func stop() {
        player?.pause(); player = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        playing = nil
    }
}
