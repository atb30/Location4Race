import Foundation

/// Potenciómetros de doble pedal (Favero Assioma Duo en modo «Dual channel»,
/// PowerTap P1…): cada pedal se anuncia por separado y manda solo la potencia
/// de su pierna. Si hay vinculados dos potenciómetros se suman; si uno de los
/// dos deja de dar datos, el otro cuenta doble para no quedarse en la mitad.
public enum PedalPower {
    public enum Side: String, Equatable, Sendable { case left = "L", right = "R" }

    /// Lado del pedal según su nombre: "ASSIOMA12345L", "Assioma R", "P1-L"…
    /// Solo si la L/R final va tras un número o un separador, para no
    /// confundir nombres como "POWER".
    public static func side(ofName name: String) -> Side? {
        let trimmed = name.trimmingCharacters(in: .whitespaces).uppercased()
        guard trimmed.count >= 2, let last = trimmed.last else { return nil }
        let before = trimmed[trimmed.index(trimmed.endIndex, offsetBy: -2)]
        guard before.isNumber || " -_".contains(before) else { return nil }
        switch last {
        case "L": return .left
        case "R": return .right
        default: return nil
        }
    }

    /// Marca del pedal sin números ni lado ("ASSIOMA"), para buscar su pareja.
    public static func family(ofName name: String) -> String {
        String(name.uppercased().prefix { $0.isLetter })
    }

    /// Pedal pareja de `name` entre los candidatos: mismo fabricante, lado
    /// contrario. Devuelve el primero (los candidatos vienen ordenados por señal).
    public static func partnerIndex(of name: String, in candidates: [String]) -> Int? {
        guard let side = side(ofName: name) else { return nil }
        let family = family(ofName: name)
        guard !family.isEmpty else { return nil }
        return candidates.firstIndex { other in
            guard let otherSide = self.side(ofName: other) else { return false }
            return otherSide != side && self.family(ofName: other) == family
        }
    }

    /// Potencia total a partir de cada potenciómetro vinculado (nil = sin datos
    /// recientes). Uno solo: su valor. Dos: la suma; si solo responde uno, el doble.
    public static func total(_ values: [Int?]) -> Int? {
        let present = values.compactMap { $0 }
        guard !present.isEmpty else { return nil }
        if values.count == 2 && present.count == 1 { return present[0] * 2 }
        if values.count <= 1 { return present[0] }
        return present.reduce(0, +)
    }

    /// Porcentaje de la pierna izquierda (0…100) si se conocen los dos lados.
    public static func leftBalance(left: Int?, right: Int?) -> Int? {
        guard let left, let right, left >= 0, right >= 0, left + right > 0 else { return nil }
        return Int((Double(left) * 100 / Double(left + right)).rounded())
    }
}
