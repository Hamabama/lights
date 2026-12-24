import Foundation
import CoreBluetooth

let args = CommandLine.arguments
let secs = args.count > 1 ? (Double(args[1]) ?? 8.0) : 8.0
let outPath: String? = args.count > 2 ? args[2] : nil

var lines: [String] = []
func emit(_ s: String) {
    lines.append(s)
    print(s)
    fflush(stdout)
}

func finish(_ code: Int32) -> Never {
    if let p = outPath {
        try? lines.joined(separator: "\n").write(toFile: p, atomically: true, encoding: .utf8)
    }
    exit(code)
}

final class Scanner: NSObject, CBCentralManagerDelegate {
    var central: CBCentralManager!
    var seen: [UUID: CBPeripheral] = [:]
    let duration: TimeInterval

    init(duration: TimeInterval) {
        self.duration = duration
        super.init()
    }

    func start() {
        central = CBCentralManager(delegate: self, queue: nil)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            emit("STATE\tpoweredOn")
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { _ in
                central.stopScan()
                emit("--- total: \(self.seen.count) device(s) ---")
                finish(0)
            }
        case .unauthorized:
            emit("ERROR\tBluetooth permission denied for this process. Allow Bluetooth in System Settings > Privacy & Security.")
            finish(2)
        case .poweredOff:
            emit("ERROR\tBluetooth is off.")
            finish(3)
        default:
            emit("STATE\t\(central.state.rawValue)")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        if seen[peripheral.identifier] == nil {
            seen[peripheral.identifier] = peripheral
            let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? "<no name>"
            let svcs = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map { $0.uuidString } ?? []
            let mfg = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
            let mfgStr = mfg.map { $0.map { String(format: "%02x", $0) }.joined() } ?? ""
            emit("DEVICE\t\(peripheral.identifier.uuidString)\t\(name)\tRSSI=\(RSSI)\tservices=\(svcs.joined(separator: ","))\tmfg=\(mfgStr)")
        }
    }
}

let scanner = Scanner(duration: secs)
scanner.start()
RunLoop.main.run()
