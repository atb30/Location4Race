@preconcurrency import CoreBluetooth
import Combine
import Foundation
import Location4RaceCore

struct CyclingTelemetry: Equatable {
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

    @Published private(set) var names: [UUID: String] = [:]
    @Published private(set) var connected: Set<UUID> = []
    @Published private(set) var selected: Set<UUID> = []
    @Published private(set) var isScanning = false
    @Published private(set) var status = "Busca sensores Bluetooth cercanos."

    private let preferenceKey = "location4race.cycling-sensors"
    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var data: [UUID: SensorData] = [:]
    private var wantsScan = false

    override init() {
        super.init()
        let saved = UserDefaults.standard.dictionary(forKey: preferenceKey) ?? [:]
        names = Dictionary(uniqueKeysWithValues: saved.compactMap { key, value in
            guard let id = UUID(uuidString: key), let name = value as? String else { return nil }
            return (id, name)
        })
        selected = Set(names.keys)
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
        wantsScan = false
        updateScan()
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
        guard let peripheral = peripherals[id], let central, central.state == .poweredOn else { return }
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

    private func saveSelection() {
        let saved = Dictionary(uniqueKeysWithValues: selected.map { ($0.uuidString, names[$0] ?? "Sensor Bluetooth") })
        UserDefaults.standard.set(saved, forKey: preferenceKey)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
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
        case .cadence:
            if let event = CyclingMeasurements.cadenceEvent(bytes) {
                updateCadence(event, metric: metric, now: now, samples: &samples)
            }
        case .power:
            if let power = CyclingMeasurements.power(bytes) {
                samples.power = Reading(value: power.watts, date: now)
                if let event = power.crank { updateCadence(event, metric: metric, now: now, samples: &samples) }
            }
        }
        data[id] = samples
    }

    private func updateCadence(_ event: CyclingMeasurements.CrankEvent, metric: Metric, now: Date, samples: inout SensorData) {
        if let previous = samples.crank[metric] {
            let gap = now.timeIntervalSince(previous.changedAt)
            if previous.event == event {
                if gap >= 3 { samples.cadence[metric] = Reading(value: 0, date: now) }
                return
            }
            if gap < 8, let rpm = event.cadence(since: previous.event) {
                samples.cadence[metric] = Reading(value: rpm, date: now)
            } else {
                samples.cadence[metric] = nil
            }
        }
        samples.crank[metric] = CrankState(event: event, changedAt: now)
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
            power: latest(data.values.compactMap(\.power))
        )
    }
}
