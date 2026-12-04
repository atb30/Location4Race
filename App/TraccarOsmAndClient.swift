import CoreLocation
import Foundation

enum TrackingTransportError: LocalizedError {
    case invalidEndpoint
    case notAuthorized
    case rejected(Int)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint: return "La dirección de seguimiento no está configurada de forma segura."
        case .notAuthorized: return "Este dispositivo todavía no está autorizado en Track4Race."
        case .rejected(let status): return "El servidor de seguimiento respondió con el estado \(status)."
        }
    }
}

struct TraccarOsmAndClient: Sendable {
    let endpoint: URL

    func send(location: CLLocation, deviceID: String, telemetry: CyclingTelemetry) async throws {
        guard endpoint.scheme?.lowercased() == "https" else { throw TrackingTransportError.invalidEndpoint }
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw TrackingTransportError.invalidEndpoint
        }
        var query = components.queryItems ?? []
        query.append(contentsOf: [
            URLQueryItem(name: "id", value: deviceID),
            URLQueryItem(name: "lat", value: String(format: "%.7f", locale: Locale(identifier: "en_US_POSIX"), location.coordinate.latitude)),
            URLQueryItem(name: "lon", value: String(format: "%.7f", locale: Locale(identifier: "en_US_POSIX"), location.coordinate.longitude)),
            URLQueryItem(name: "timestamp", value: ISO8601DateFormatter().string(from: location.timestamp)),
            URLQueryItem(name: "altitude", value: String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), location.altitude)),
            URLQueryItem(name: "accuracy", value: String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), location.horizontalAccuracy)),
        ])
        components.queryItems = query + telemetry.queryItems
        guard let url = components.url else { throw TrackingTransportError.invalidEndpoint }

        let request = URLRequest(url: url, timeoutInterval: 5)
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw TrackingTransportError.rejected(-1) }
        if http.statusCode == 400 || http.statusCode == 404 { throw TrackingTransportError.notAuthorized }
        guard (200..<300).contains(http.statusCode) else { throw TrackingTransportError.rejected(http.statusCode) }
    }
}
