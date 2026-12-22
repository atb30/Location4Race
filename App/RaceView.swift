import SwiftUI
import UIKit

/// Pantalla mientras el seguimiento está en marcha: lecturas grandes, estado
/// del envío y botón de detener que hay que mantener pulsado.
struct RaceView: View {
    @EnvironmentObject private var tracking: TrackingModel
    @ObservedObject var sensors: CyclingSensors

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let values = sensors.telemetry(at: context.date)
            VStack(spacing: 14) {
                HStack {
                    HStack(spacing: 8) {
                        LiveDot()
                        Text("EN DIRECTO").font(.system(size: 13, weight: .heavy)).tracking(0.4)
                    }
                    .foregroundColor(.l4rGreen)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(Color.l4rGreenSoft))
                    Spacer()
                    Text(elapsed(at: context.date)).font(.system(size: 22, weight: .heavy)).monospacedDigit()
                        .accessibilityLabel("Tiempo \(elapsed(at: context.date))")
                }

                VStack(alignment: .leading, spacing: 4) {
                    Label("Potencia", systemImage: SensorKind.power.symbol).font(.system(size: 13, weight: .semibold)).opacity(0.85)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(values.power.map(String.init) ?? "—").font(.system(size: 76, weight: .black)).monospacedDigit()
                            .minimumScaleFactor(0.6).lineLimit(1)
                        Text("W").font(.system(size: 22, weight: .bold)).opacity(0.8)
                    }
                    if let pedals = pedalLine(at: context.date) {
                        Text(pedals).font(.system(size: 13, weight: .semibold)).opacity(0.85)
                    }
                }
                .foregroundColor(.white)
                .padding(.horizontal, 20).padding(.vertical, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 24).fill(Color.l4rNavy))

                HStack(spacing: 12) {
                    tile(.heart, values.heartRate)
                    tile(.cadence, values.cadence)
                }

                VStack(spacing: 0) {
                    statusRow("mappin.and.ellipse", "Posición enviada", lastSent(at: context.date))
                    Divider()
                    statusRow("antenna.radiowaves.left.and.right", "Cobertura",
                              tracking.pendingCount > 1 ? ("\(tracking.pendingCount) en cola", Color.l4rAmber) : ("Al día", Color.l4rGreen))
                    Divider()
                    statusRow("sensor.tag.radiowaves.forward", "Sensores", sensorState)
                }
                .padding(.horizontal, 14)
                .background(RoundedRectangle(cornerRadius: 18).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.l4rLine))

                HStack(spacing: 10) {
                    Image(systemName: "dot.radiowaves.left.and.right").foregroundColor(.l4rNavy)
                    Text("Tu equipo te ve en Track4Race. No hace falta tocar nada.")
                        .font(.caption).foregroundColor(.l4rNavy)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.l4rNavySoft))

                Spacer(minLength: 0)
                HoldToStopButton(action: tracking.stopTracking)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 20)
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
        let text = ago < 60 ? "hace \(ago) s" : "hace \(ago / 60) min"
        return (text, ago <= 15 ? .l4rGreen : .l4rAmber)
    }

    private var sensorState: (String, Color) {
        let total = sensors.selected.count
        guard total > 0 else { return ("Sin sensores", .l4rMuted) }
        let ok = sensors.selected.filter { sensors.connected.contains($0) }.count
        return ("\(ok) de \(total) OK", ok == total ? .l4rGreen : .l4rAmber)
    }

    /// Con dos pedales: reparto izquierda/derecha, o aviso si falta uno.
    private func pedalLine(at date: Date) -> String? {
        guard sensors.powerSensorIDs.count == 2 else { return nil }
        if sensors.livePedals(at: date) == 1 { return "Solo llega 1 pedal · potencia estimada (×2)" }
        guard let left = sensors.pedalBalance(at: date) else { return nil }
        return "Izq. \(left) % · Der. \(100 - left) %"
    }

    private func tile(_ kind: SensorKind, _ value: Int?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(kind.title, systemImage: kind.symbol).font(.system(size: 13, weight: .semibold)).foregroundColor(kind.tint)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value.map(String.init) ?? "—").font(.system(size: 44, weight: .black)).monospacedDigit()
                Text(kind.unit).font(.system(size: 14, weight: .semibold)).foregroundColor(.l4rMuted)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.l4rLine))
    }

    private func statusRow(_ symbol: String, _ title: String, _ value: (String, Color)) -> some View {
        HStack {
            Label(title, systemImage: symbol).font(.system(size: 14)).foregroundColor(.l4rInk)
            Spacer()
            Text(value.0).font(.system(size: 14, weight: .bold)).foregroundColor(value.1)
        }
        .padding(.vertical, 11)
    }
}

private struct LiveDot: View {
    @State private var dim = false
    var body: some View {
        Circle().fill(Color.l4rGreen).frame(width: 9, height: 9)
            .opacity(dim ? 0.25 : 1)
            .animation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true), value: dim)
            .onAppear { dim = true }
            .accessibilityHidden(true)
    }
}

/// Detener solo tras mantener pulsado 1,2 s: evita pararlo con un roce.
struct HoldToStopButton: View {
    let action: () -> Void
    @State private var holding = false

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 18).fill(Color.white)
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 18).fill(Color.l4rRedSoft)
                    .frame(width: holding ? geo.size.width : 0)
                    .animation(holding ? .linear(duration: 1.2) : .easeOut(duration: 0.2), value: holding)
            }
            HStack(spacing: 10) {
                Image(systemName: "stop.fill")
                Text("Mantén pulsado para detener")
            }
            .font(.system(size: 16, weight: .bold))
            .foregroundColor(.l4rRed)
            .frame(maxWidth: .infinity)
        }
        .frame(height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.l4rRed, lineWidth: 2))
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .onLongPressGesture(minimumDuration: 1.2, maximumDistance: 40, pressing: { holding = $0 }, perform: {
            holding = false
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            action()
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Detener seguimiento")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}
