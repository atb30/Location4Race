import AVFoundation
import SwiftUI
import UIKit

/// Graba mensajes de voz cortos (AAC mono, m4a) para la dirección del equipo.
@MainActor
final class VoiceRecorder: NSObject, ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var seconds = 0
    @Published var denied = false

    static let maxSeconds = 120
    private var recorder: AVAudioRecorder?
    private var startedAt: Date?
    private var timer: Timer?
    private var onAutoStop: ((URL, Double) -> Void)?

    func start(onAutoStop: @escaping (URL, Double) -> Void) {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .denied:
            denied = true
            return
        case .undetermined:
            session.requestRecordPermission { granted in
                Task { @MainActor in self.denied = !granted }
            }
            return   // la primera vez solo se pide permiso; la siguiente pulsación ya graba
        default:
            break
        }
        do {
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetooth, .duckOthers])
            try session.setActive(true)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("voz-\(UUID().uuidString).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 22_050,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 32_000,
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            guard recorder.record() else { return }
            self.recorder = recorder
            self.onAutoStop = onAutoStop
            startedAt = Date()
            seconds = 0
            isRecording = true
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
        } catch {
            isRecording = false
        }
    }

    private func tick() {
        guard let startedAt, isRecording else { return }
        seconds = Int(Date().timeIntervalSince(startedAt))
        if seconds >= Self.maxSeconds, let done = finish() { onAutoStop?(done.0, done.1) }
    }

    /// Termina y devuelve la grabación (nil si fue demasiado corta).
    func finish() -> (URL, Double)? {
        guard let recorder, let startedAt else { return nil }
        let duration = Date().timeIntervalSince(startedAt)
        recorder.stop()
        cleanup()
        guard duration >= 0.7 else { try? FileManager.default.removeItem(at: recorder.url); return nil }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        return (recorder.url, duration)
    }

    func cancel() {
        guard let recorder else { return }
        recorder.stop()
        try? FileManager.default.removeItem(at: recorder.url)
        cleanup()
    }

    private func cleanup() {
        timer?.invalidate(); timer = nil
        recorder = nil; startedAt = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Botón «mantén pulsado para hablar»: al soltar se envía; si arrastras el dedo
/// fuera del botón, se cancela.
struct HoldToTalkButton: View {
    @ObservedObject var inbox: StaffInbox
    var large = false
    @StateObject private var recorder = VoiceRecorder()
    @State private var cancelling = false
    @State private var pressed = false

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: recorder.isRecording ? "waveform" : "mic.fill")
                    .font(.system(size: large ? 22 : 18, weight: .bold))
                if large || recorder.isRecording {
                    Text(recorder.isRecording
                         ? (cancelling ? "Suelta para cancelar" : "Grabando \(recorder.seconds) s · suelta para enviar")
                         : "Mantén pulsado para hablar")
                        .font(.system(size: large ? 17 : 15, weight: .heavy))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .foregroundColor(.white)
            .frame(maxWidth: large || recorder.isRecording ? .infinity : nil)
            .frame(width: large || recorder.isRecording ? nil : 46, height: large ? 60 : 46)
            .background(
                RoundedRectangle(cornerRadius: large ? 18 : 23)
                    .fill(recorder.isRecording ? (cancelling ? Color.l4rMuted : Color.l4rRed) : (large ? Color.l4rNavy : Color.l4rRed))
            )
            .scaleEffect(recorder.isRecording ? 1.03 : 1)
            .animation(.easeOut(duration: 0.15), value: recorder.isRecording)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !pressed {
                            pressed = true
                            recorder.start { url, duration in inbox.sendVoice(recording: url, duration: duration) }
                        }
                        cancelling = abs(value.translation.height) > 80 || abs(value.translation.width) > 120
                    }
                    .onEnded { _ in
                        if cancelling { recorder.cancel() }
                        else if let done = recorder.finish() { inbox.sendVoice(recording: done.0, duration: done.1) }
                        cancelling = false
                        pressed = false
                    }
            )
            .accessibilityLabel("Mantén pulsado para grabar un mensaje de voz")
            if recorder.denied {
                Button("Permite el micrófono en Ajustes") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .font(.caption.weight(.bold)).foregroundColor(.l4rRed)
            }
        }
    }
}
