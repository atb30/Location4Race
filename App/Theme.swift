import SwiftUI

/// Colores de Track4Race (azul marino como color principal).
extension Color {
    static let l4rNavy = Color(red: 20 / 255, green: 48 / 255, blue: 94 / 255)
    static let l4rNavySoft = Color(red: 228 / 255, green: 236 / 255, blue: 248 / 255)
    static let l4rGround = Color(red: 243 / 255, green: 245 / 255, blue: 249 / 255)
    static let l4rInk = Color(red: 15 / 255, green: 27 / 255, blue: 45 / 255)
    static let l4rMuted = Color(red: 91 / 255, green: 101 / 255, blue: 119 / 255)
    static let l4rLine = Color(red: 227 / 255, green: 232 / 255, blue: 240 / 255)
    static let l4rGreen = Color(red: 30 / 255, green: 127 / 255, blue: 79 / 255)
    static let l4rGreenSoft = Color(red: 227 / 255, green: 244 / 255, blue: 236 / 255)
    static let l4rRed = Color(red: 194 / 255, green: 37 / 255, blue: 58 / 255)
    static let l4rRedSoft = Color(red: 251 / 255, green: 231 / 255, blue: 234 / 255)
    static let l4rAmber = Color(red: 180 / 255, green: 83 / 255, blue: 9 / 255)
}

/// Los tres huecos de sensor de la pantalla de inicio.
enum SensorKind: String, CaseIterable, Identifiable {
    case heart, power, cadence

    var id: String { rawValue }

    var title: String {
        switch self {
        case .heart: return "Pulso"
        case .power: return "Potencia"
        case .cadence: return "Cadencia"
        }
    }

    var unit: String {
        switch self {
        case .heart: return "lpm"
        case .power: return "W"
        case .cadence: return "rpm"
        }
    }

    var symbol: String {
        switch self {
        case .heart: return "heart.fill"
        case .power: return "bolt.fill"
        case .cadence: return "arrow.triangle.2.circlepath"
        }
    }

    var tint: Color { self == .heart ? .l4rRed : .l4rNavy }
    var soft: Color { self == .heart ? .l4rRedSoft : .l4rNavySoft }

    /// Qué hacer para que el sensor se despierte y aparezca.
    var wakeUp: String {
        switch self {
        case .heart: return "Ponte la banda y humedece los electrodos"
        case .power: return "Pedalea o gira las bielas unas vueltas"
        case .cadence: return "Gira las bielas unas vueltas"
        }
    }

    var addTitle: String {
        switch self {
        case .heart: return "Añadir pulso"
        case .power: return "Añadir potencia"
        case .cadence: return "Añadir cadencia"
        }
    }

    func value(in telemetry: CyclingTelemetry) -> Int? {
        switch self {
        case .heart: return telemetry.heartRate
        case .power: return telemetry.power
        case .cadence: return telemetry.cadence
        }
    }

    /// Consejos de compatibilidad (los de la pantalla anterior, por tipo).
    var tips: [(String, String)] {
        switch self {
        case .heart:
            return [
                ("Garmin HRM 200 y HRM 600", "Selecciona el modo de conexión abierto en la banda."),
                ("Otras bandas", "Polar H10, Garmin HRM-Dual, Wahoo TRACKR o Magene H603 funcionan por Bluetooth."),
            ]
        case .power:
            return [
                ("Favero Assioma DUO o DUO-Shi", "Si aparecen los dos pedales (L y R), vincula los dos: la app suma la potencia de ambos. Con el canal Bluetooth unificado aparece uno solo y ya da el total."),
                ("Garmin Rally 110/210", "Permite las conexiones abiertas desde Garmin Connect."),
                ("Shimano FC-R9200-P y FC-R8100-P", "Selecciona el modo Cycling Power en E-TUBE PROJECT Cyclist."),
                ("Magene P505/P515", "Aparecen como potenciómetros Bluetooth normales."),
            ]
        case .cadence:
            return [
                ("¿Tienes potenciómetro?", "La mayoría ya envían la cadencia: no hace falta otro sensor."),
            ]
        }
    }
}

/// Barras de señal a partir del RSSI.
struct SignalBars: View {
    let rssi: Int

    private var level: Int { rssi > -60 ? 4 : rssi > -70 ? 3 : rssi > -80 ? 2 : 1 }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...4, id: \.self) { bar in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(bar <= level ? Color.l4rNavy : Color.l4rLine)
                    .frame(width: 4, height: CGFloat(5 + bar * 4))
            }
        }
        .frame(width: 22, height: 21, alignment: .bottom)
        .accessibilityElement()
        .accessibilityLabel("Señal \(level) de 4")
    }
}
