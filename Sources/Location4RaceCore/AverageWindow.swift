import Foundation

/// Media de las lecturas de un sensor entre dos informes.
///
/// Los potenciómetros y las bandas envían una lectura por segundo o más. Si
/// en cada informe se manda solo la última, se pierde lo que pasó entre medias
/// y los vatios normalizados salen mal. Con la media de cada intervalo,
/// Track4Race puede calcular medias, normalizada y mejores esfuerzos fiables.
public struct AverageWindow: Equatable {
    private var sum: Double = 0
    private var count = 0

    public init() {}

    public var isEmpty: Bool { count == 0 }

    public mutating func add(_ value: Int) {
        sum += Double(value)
        count += 1
    }

    /// Media redondeada de lo recibido desde la última llamada, y empieza de
    /// nuevo. `nil` si no ha llegado ninguna lectura.
    public mutating func take() -> Int? {
        defer { sum = 0; count = 0 }
        guard count > 0 else { return nil }
        return Int((sum / Double(count)).rounded())
    }
}
