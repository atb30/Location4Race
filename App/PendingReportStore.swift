import Foundation

/// Guarda en disco las posiciones que aún no han llegado a Traccar, para que
/// no se pierdan si la app se cierra o el iPhone se queda sin batería mientras
/// no hay cobertura. Al volver a abrir la app se siguen enviando.
struct PendingReportStore {
    private let url: URL? = {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = base.appendingPathComponent("Location4Race", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("pending-reports.json")
    }()

    func load() -> [TrackingReport] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([TrackingReport].self, from: data)) ?? []
    }

    func save(_ reports: [TrackingReport]) {
        guard let url else { return }
        if reports.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard let data = try? JSONEncoder().encode(reports) else { return }
        // Legible con la pantalla bloqueada: el envío sigue en segundo plano.
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
