@preconcurrency import CoreBluetooth
import Combine
import Foundation
import Location4RaceCore

struct CyclingTelemetry: Equatable, Codable, Sendable {
    var heartRate: Int?
    var cadence: Int?
    var power: Int?

    var queryItems: [URLQueryItem] {
        [("heartRate", heartRate), ("cadence", cadence), ("power", power)].compactMap { name, value in
            value.map { URLQueryItem(name: name, value: String($0)) }
        }
    }
}

@MainActor
final class CyclingSensors: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private enum Metric: String, CaseIterable {
        case heart = "180D", cadence = "1816", power = "1818"

        var service: CBUUID { CBUUID(string: rawValue) }
        var characteristic: CBUUID {
            switch self {
            case .heart: return CBUUID(string: "2A37")
            case .cadence: return CBUUID(string: "2A5B")
            case .power: return CBUUID(string: "2A63")
            }
        }
    }

    private struct Reading {
        let value: Int
        let date: Date
    }

    private struct CrankState {
        let event: CyclingMeasurements.CrankEvent
        let changedAt: Date
    }

    private struct SensorData {
        var heartRate: Reading?
        var power: Reading?
        var cadence: [Metric: Reading] = [:]
        var crank: [Metric: CrankState] = [:]
    }

    struct Discovery: Equatable {
        var rssi: Int
        var kinds: Set<String>
        var seen: Date
    }

    @Published private(set) var names: [UUID: String] = [:]
    @Published private(set) var discovered: [UUID: Discovery] = [:]
    @Published private(set) var bluetoothState = "unknown"
    @Published private(set) var connected: Set<UUID> = []
    @Published private(set) var selected: Set<UUID> = []
    @Published private(set) var isScanning = false
    @Published private(set) var status = "Busca sensores Bluetooth cercanos."
    /// Qué mide cada sensor vinculado ("heart", "power", "cadence"),
    /// recordado aunque no se haya vuelto a detectar.
    @Published private(set) var knownKinds: [UUID: Set<String>] = [:]
    private let kindsKey = "location4race.sensor-kinds"

    private let preferenceKey = "location4race.cycling-sensors"
    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var data: [UUID: SensorData] = [:]
    /// Lecturas acumuladas desde el último informe, para enviar medias.
    private var windows: [String: AverageWindow] = [:]
    private var wantsScan = false
    private var scanStopTask: Task<Void, Never>?

    override init() {
        super.init()
        let saved = UserDefaults.standard.dictionary(forKey: preferenceKey) ?? [:]
        names = Dictionary(uniqueKeysWithValues: saved.compactMap { key, value in
            guard let id = UUID(uuidString: key), let name = value as? String else { return nil }
            return (id, name)
        })
        selected = Set(names.keys)
        let savedKinds = UserDefaults.standard.dictionary(forKey: kindsKey) as? [String: [String]] ?? [:]
        knownKinds = Dictionary(uniqueKeysWithValues: savedKinds.compactMap { key, value in
            UUID(uuidString: key).map { ($0, Set(value)) }
        })
        if !selected.isEmpty { activate() }
    }

    private func activate() {
        if central == nil { central = CBCentralManager(delegate: self, queue: nil) }
    }

    func startScan() {
        wantsScan = true
        activate()
        updateScan()
    }

    func stopScan() {
        scanStopTask?.cancel()
        scanStopTask = nil
        wantsScan = false
        updateScan()
    }

    /// Búsqueda pedida desde Track4Race: se para sola pasados unos segundos.
    func scan(for seconds: TimeInterval) {
        startScan()
        scanStopTask?.cancel()
        scanStopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.stopScan()
        }
    }

    /// Vincula el sensor con mejor señal de cada tipo (pulso, potencia, cadencia).
    func connectBest() {
        let recent = discovered.filter { Date().timeIntervalSince($0.value.seen) < 120 && !selected.contains($0.key) }
        var chosen = Set<UUID>()
        for kind in ["heart", "power", "cadence"] {
            let covered = selected.contains { discovered[$0]?.kinds.contains(kind) == true }
            if covered { continue }
            let candidates = recent.filter { $0.value.kinds.contains(kind) }.sorted { $0.value.rssi > $1.value.rssi }
            if let best = candidates.first {
                chosen.insert(best.key)
                // Pedales dobles: vincular también el otro pedal de la pareja.
                if kind == "power", let name = names[best.key] {
                    let others = candidates.dropFirst().map(\.key)
                    if let index = PedalPower.partnerIndex(of: name, in: others.map { names[$0] ?? "" }) {
                        chosen.insert(others[index])
                    }
                }
            }
        }
        for id in chosen { connect(id) }
    }

    func forgetAll() {
        for id in Array(selected) { forget(id) }
    }

    private func updateScan() {
        guard let central, central.state == .poweredOn else { return }
        if wantsScan && !central.isScanning {
            let services = Metric.allCases.map(\.service)
            for peripheral in central.retrieveConnectedPeripherals(withServices: services) {
                register(peripheral, name: peripheral.name, using: central)
            }
            central.scanForPeripherals(withServices: services)
        } else if !wantsScan && central.isScanning {
            central.stopScan()
        }
        isScanning = central.isScanning
        status = isScanning ? "Buscando sensores…" : "Busca sensores Bluetooth cercanos."
    }

    func connect(_ id: UUID) {
        guard let central, central.state == .poweredOn else {
            // Bluetooth aún no listo: se guarda y se conecta al encenderse.
            selected.insert(id)
            saveSelection()
            activate()
            return
        }
        if peripherals[id] == nil, let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            peripherals[id] = known
        }
        guard let peripheral = peripherals[id] else { return }
        selected.insert(id)
        saveSelection()
        connect(peripheral, using: central)
    }

    private func connect(_ peripheral: CBPeripheral, using central: CBCentralManager) {
        peripheral.delegate = self
        if peripheral.state == .connected {
            centralManager(central, didConnect: peripheral)
        } else if peripheral.state == .disconnected {
            central.connect(peripheral)
        }
    }

    func forget(_ id: UUID) {
        selected.remove(id)
        connected.remove(id)
        data[id] = nil
        if let peripheral = peripherals[id] { central?.cancelPeripheralConnection(peripheral) }
        saveSelection()
    }

    /// Lo que mide un sensor: lo anunciado al buscarlo y lo visto al conectarlo.
    func kinds(of id: UUID) -> Set<String> {
        (knownKinds[id] ?? []).union(discovered[id]?.kinds ?? [])
    }

    private func learn(_ kind: String, for id: UUID) {
        guard !(knownKinds[id]?.contains(kind) ?? false) else { return }
        knownKinds[id, default: []].insert(kind)
        let saved = Dictionary(uniqueKeysWithValues: knownKinds.map { ($0.key.uuidString, Array($0.value).sorted()) })
        UserDefaults.standard.set(saved, forKey: kindsKey)
    }

    private func saveSelection() {
        let saved = Dictionary(uniqueKeysWithValues: selected.map { ($0.uuidString, names[$0] ?? "Sensor Bluetooth") })
        UserDefaults.standard.set(saved, forKey: preferenceKey)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: bluetoothState = "poweredOn"
        case .poweredOff: bluetoothState = "poweredOff"
        case .unauthorized: bluetoothState = "unauthorized"
        case .unsupported: bluetoothState = "unsupported"
        case .resetting: bluetoothState = "resetting"
        default: bluetoothState = "unknown"
        }
        guard central.state == .poweredOn else {
            connected.removeAll()
            data.removeAll()
            isScanning = false
            switch central.state {
            case .unauthorized: status = "Permite el acceso a Bluetooth en Ajustes."
            case .poweredOff: status = "Activa Bluetooth en el iPhone."
            case .unsupported: status = "Bluetooth LE no está disponible."
            default: status = "Preparando Bluetooth…"
            }
            return
        }
        for peripheral in central.retrievePeripherals(withIdentifiers: Array(selected)) {
            peripherals[peripheral.identifier] = peripheral
            connect(peripheral, using: central)
        }
        updateScan()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        register(peripheral, name: advertisementData[CBAdvertisementDataLocalNameKey] as? String, using: central)
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        var kinds = discovered[peripheral.identifier]?.kinds ?? []
        for service in services {
            switch service.uuidString {
            case Metric.heart.rawValue: kinds.insert("heart")
            case Metric.power.rawValue: kinds.insert("power")
            case Metric.cadence.rawValue: kinds.insert("cadence")
            default: break
            }
        }
        let rssi = RSSI.intValue == 127 ? (discovered[peripheral.identifier]?.rssi ?? -100) : RSSI.intValue
        discovered[peripheral.identifier] = Discovery(rssi: rssi, kinds: kinds, seen: Date())
    }

    private func register(_ peripheral: CBPeripheral, name: String?, using central: CBCentralManager) {
        let id = peripheral.identifier
        peripherals[id] = peripheral
        names[id] = name ?? peripheral.name ?? names[id] ?? "Sensor \(id.uuidString.prefix(4))"
        if selected.contains(id), !connected.contains(id) { connect(peripheral, using: central) }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard selected.contains(peripheral.identifier) else {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        connected.insert(peripheral.identifier)
        peripheral.discoverServices(Metric.allCases.map(\.service))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let id = peripheral.identifier
        connected.remove(id)
        data[id] = nil
        if selected.contains(id), central.state == .poweredOn { connect(peripheral, using: central) }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        status = "No se pudo conectar. Despierta el sensor y vuelve a buscarlo."
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, connected.contains(peripheral.identifier) else { return }
        for service in peripheral.services ?? [] {
            guard let metric = Metric(rawValue: service.uuid.uuidString) else { continue }
            switch metric {
            case .heart: learn("heart", for: peripheral.identifier)
            case .power: learn("power", for: peripheral.identifier)
            case .cadence: learn("cadence", for: peripheral.identifier)
            }
            peripheral.discoverCharacteristics([metric.characteristic], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil, connected.contains(peripheral.identifier) else { return }
        for characteristic in service.characteristics ?? [] where characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate) {
            peripheral.setNotifyValue(true, for: characteristic)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let id = peripheral.identifier
        guard error == nil, connected.contains(id), let value = characteristic.value,
              let metric = Metric.allCases.first(where: { $0.characteristic == characteristic.uuid }) else { return }
        let bytes = Array(value)
        let now = Date()
        var samples = data[id] ?? SensorData()
        switch metric {
        case .heart:
            samples.heartRate = CyclingMeasurements.heartRate(bytes).map { Reading(value: $0, date: now) }
            if let bpm = samples.heartRate?.value { record("heart", bpm) }
        case .cadence:
            if let event = CyclingMeasurements.cadenceEvent(bytes) {
                updateCadence(event, metric: metric, now: now, samples: &samples)
            }
        case .power:
            if let power = CyclingMeasurements.power(bytes) {
                samples.power = Reading(value: power.watts, date: now)
                record("power.\(id.uuidString)", max(0, power.watts))
                if let event = power.crank {
                    // Este potenciómetro también da la cadencia.
                    learn("cadence", for: id)
                    updateCadence(event, metric: metric, now: now, samples: &samples)
                }
            }
        }
        data[id] = samples
    }

    private func updateCadence(_ event: CyclingMeasurements.CrankEvent, metric: Metric, now: Date, samples: inout SensorData) {
        if let previous = samples.crank[metric] {
            let gap = now.timeIntervalSince(previous.changedAt)
            if previous.event == event {
                if gap >= 3 {
                    samples.cadence[metric] = Reading(value: 0, date: now)
                    record(cadenceKey(metric), 0)
                }
                return
            }
            if gap < 8, let rpm = event.cadence(since: previous.event) {
                samples.cadence[metric] = Reading(value: rpm, date: now)
                record(cadenceKey(metric), rpm)
            } else {
                samples.cadence[metric] = nil
            }
        }
        samples.crank[metric] = CrankState(event: event, changedAt: now)
    }

    private func record(_ key: String, _ value: Int) {
        windows[key, default: AverageWindow()].add(value)
    }

    private func cadenceKey(_ metric: Metric) -> String {
        metric == .cadence ? "cadence.sensor" : "cadence.power"
    }

    /// Lo que va en cada informe: la media de cada métrica desde el informe
    /// anterior. Si en ese intervalo no llegó ninguna lectura, la última
    /// reciente (como antes). Siempre vacía las medias acumuladas.
    func reportTelemetry(at now: Date) -> CyclingTelemetry {
        let latest = telemetry(at: now)
        let heart = windows["heart"]?.take()
        // Cada potenciómetro por separado: con dos pedales se suman.
        let pedals = powerSensorIDs
        let pedalValues = pedals.map { windows["power.\($0.uuidString)"]?.take() ?? freshPower($0, at: now) }
        for key in windows.keys where key.hasPrefix("power.") { _ = windows[key]?.take() }
        let power = PedalPower.total(pedalValues)
        let sensorCadence = windows["cadence.sensor"]?.take()
        let powerCadence = windows["cadence.power"]?.take()
        return CyclingTelemetry(
            heartRate: heart ?? latest.heartRate,
            cadence: sensorCadence ?? powerCadence ?? latest.cadence,
            power: power ?? latest.power
        )
    }

    func telemetry(at now: Date) -> CyclingTelemetry {
        func latest(_ readings: [Reading]) -> Int? {
            readings.filter { (0...8).contains(now.timeIntervalSince($0.date)) }
                .max { $0.date < $1.date }?.value
        }
        return CyclingTelemetry(
            heartRate: latest(data.values.compactMap(\.heartRate)),
            cadence: latest(data.values.compactMap { $0.cadence[.cadence] })
                ?? latest(data.values.compactMap { $0.cadence[.power] }),
            power: PedalPower.total(powerSensorIDs.map { freshPower($0, at: now) })
                ?? latest(data.values.compactMap(\.power))
        )
    }

    /// Potenciómetros vinculados (dos si son pedales dobles).
    var powerSensorIDs: [UUID] {
        selected.filter { kinds(of: $0).contains("power") }.sorted { $0.uuidString < $1.uuidString }
    }

    /// Lado del pedal ("L"/"R") si el nombre lo indica.
    func pedalSide(_ id: UUID) -> PedalPower.Side? {
        names[id].flatMap(PedalPower.side(ofName:))
    }

    private func freshPower(_ id: UUID, at now: Date) -> Int? {
        guard let reading = data[id]?.power, (0...8).contains(now.timeIntervalSince(reading.date)) else { return nil }
        return max(0, reading.value)
    }

    /// Reparto izquierda/derecha (% izquierda) con dos pedales identificados.
    func pedalBalance(at now: Date) -> Int? {
        let pedals = powerSensorIDs
        guard pedals.count == 2 else { return nil }
        let left = pedals.first { pedalSide($0) == .left }
        let right = pedals.first { pedalSide($0) == .right }
        guard let left, let right else { return nil }
        return PedalPower.leftBalance(left: freshPower(left, at: now), right: freshPower(right, at: now))
    }

    /// Pedales que están dando potencia ahora mismo (para avisar si falta uno).
    func livePedals(at now: Date) -> Int {
        powerSensorIDs.filter { freshPower($0, at: now) != nil }.count
    }

    /// Estado para el panel de Track4Race (sin datos personales).
    func remoteReport(at now: Date) -> [String: Any] {
        func entry(_ id: UUID) -> [String: Any] {
            var item: [String: Any] = [
                "id": id.uuidString,
                "name": names[id] ?? "Sensor Bluetooth",
                "kinds": Array(discovered[id]?.kinds ?? []).sorted(),
                "connected": connected.contains(id),
            ]
            if let rssi = discovered[id]?.rssi { item["rssi"] = rssi }
            return item
        }
        let recent = discovered
            .filter { now.timeIntervalSince($0.value.seen) < 120 && !selected.contains($0.key) }
            .sorted { $0.value.rssi > $1.value.rssi }
            .map(\.key)
        let values = telemetry(at: now)
        var readings: [String: Int] = [:]
        if let v = values.heartRate { readings["heartRate"] = v }
        if let v = values.cadence { readings["cadence"] = v }
        if let v = values.power { readings["power"] = v }
        return [
            "bluetooth": bluetoothState,
            "scanning": isScanning,
            "discovered": recent.prefix(30).map(entry),
            "paired": selected.sorted { $0.uuidString < $1.uuidString }.map(entry),
            "telemetry": readings,
        ]
    }
}
