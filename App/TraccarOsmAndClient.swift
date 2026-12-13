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

/// One GPS fix plus the sensor averages since the previous report.
/// Codable so the offline queue survives the app being closed.
struct TrackingReport: Sendable, Codable {
    let latitude: Double
    let longitude: Double
    let timestamp: Date
    let altitude: Double
    let accuracy: Double
    /// m/s, negative when unknown.
    let speed: Double
    /// Degrees from true north, negative when unknown.
    let course: Double
    let telemetry: CyclingTelemetry
    /// Activity this report belongs to: the start time (epoch seconds) of the
    /// tracking session. Track4Race groups positions into activities with it.
    let session: Int64

    init(location: CLLocation, telemetry: CyclingTelemetry, session: Int64) {
        latitude = location.coordinate.latitude
        longitude = location.coordinate.longitude
        timestamp = location.timestamp
        altitude = location.altitude
        accuracy = location.horizontalAccuracy
        speed = location.speed
        course = location.course
        self.telemetry = telemetry
        self.session = session
    }
}

struct TraccarOsmAndClient: Sendable {
    let endpoint: URL

    /// Dedicated session: short timeouts, kept-alive HTTPS connection reused
    /// between reports, no waiting for connectivity (the queue retries).
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 8
        configuration.waitsForConnectivity = false
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.allowsExpensiveNetworkAccess = true
        configuration.allowsConstrainedNetworkAccess = true
        return URLSession(configuration: configuration)
    }()

    private static let posix = Locale(identifier: "en_US_POSIX")

    private static func number(_ format: String, _ value: Double) -> String {
        String(format: format, locale: posix, value)
    }

    func send(_ report: TrackingReport, deviceID: String) async throws {
        guard endpoint.scheme?.lowercased() == "https" else { throw TrackingTransportError.invalidEndpoint }
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw TrackingTransportError.invalidEndpoint
        }
        var query = components.queryItems ?? []
        query.append(contentsOf: [
            URLQueryItem(name: "id", value: deviceID),
            URLQueryItem(name: "lat", value: Self.number("%.7f", report.latitude)),
            URLQueryItem(name: "lon", value: Self.number("%.7f", report.longitude)),
            // Epoch milliseconds keeps sub-second precision for 2 s reports.
            URLQueryItem(name: "timestamp", value: String(Int64((report.timestamp.timeIntervalSince1970 * 1000).rounded()))),
            URLQueryItem(name: "altitude", value: Self.number("%.1f", report.altitude)),
            URLQueryItem(name: "accuracy", value: Self.number("%.1f", report.accuracy)),
        ])
        // OsmAnd protocol: speed in knots, bearing in degrees.
        if report.speed >= 0 {
            query.append(URLQueryItem(name: "speed", value: Self.number("%.2f", report.speed * 1.943_844_5)))
        }
        if report.course >= 0 {
            query.append(URLQueryItem(name: "bearing", value: Self.number("%.1f", report.course)))
        }
        if report.session > 0 {
            query.append(URLQueryItem(name: "session", value: String(report.session)))
        }
        components.queryItems = query + report.telemetry.queryItems
        guard let url = components.url else { throw TrackingTransportError.invalidEndpoint }

        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        let (_, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw TrackingTransportError.rejected(-1) }
        if http.statusCode == 400 || http.statusCode == 404 { throw TrackingTransportError.notAuthorized }
        guard (200..<300).contains(http.statusCode) else { throw TrackingTransportError.rejected(http.statusCode) }
    }
}
