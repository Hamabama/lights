import Foundation
import CoreBluetooth

final class Inspector: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    let targetUUID: UUID
    let outPath: String
    var central: CBCentralManager!
    var peripheral: CBPeripheral?
    var done = false
    var lines: [String] = []

    init(targetUUID: UUID, outPath: String) {
        self.targetUUID = targetUUID
        self.outPath = outPath
        super.init()
    }

    func emit(_ s: String) {
        lines.append(s)
        print(s)
        fflush(stdout)
    }

    func finish(_ code: Int32) -> Never {
        try? lines.joined(separator: "\n").write(toFile: outPath, atomically: true, encoding: .utf8)
        exit(code)
    }

    func start() {
        central = CBCentralManager(delegate: self, queue: nil)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            central.scanForPeripherals(withServices: nil, options: nil)
            Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { _ in
                self.emit("ERROR\tperipheral not found in scan")
                self.finish(4)
            }
        case .unauthorized:
            emit("ERROR\tBluetooth permission denied")
            finish(2)
        case .poweredOff:
            emit("ERROR\tBluetooth is off")
            finish(3)
        default:
            break
        }
    }

    func connect(_ p: CBPeripheral) {
        peripheral = p
        p.delegate = self
        emit("CONNECTING\t\(p.identifier.uuidString)\t\(p.name ?? "<no name>")")
        Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { _ in
            if !self.done {
                self.emit("ERROR\tconnect timeout")
                self.finish(5)
            }
        }
        central.connect(p, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        if peripheral.identifier == targetUUID {
            central.stopScan()
            connect(peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        emit("CONNECTED\t\(peripheral.identifier.uuidString)\t\(peripheral.name ?? "<no name>")")
        peripheral.discoverServices(nil)
        Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { _ in
            if !self.done {
                self.done = true
                self.central.cancelPeripheralConnection(peripheral)
                self.finish(0)
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        emit("ERROR\tfailed to connect: \(error?.localizedDescription ?? "unknown")")
        finish(6)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if done { finish(0) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let e = error { emit("ERROR\tservices: \(e.localizedDescription)") }
        for s in peripheral.services ?? [] {
            emit("SERVICE\t\(s.uuid.uuidString)")
            peripheral.discoverCharacteristics(nil, for: s)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let e = error { emit("ERROR\tchars: \(e.localizedDescription)") }
        for c in service.characteristics ?? [] {
            var props: [String] = []
            if c.properties.contains(.read) { props.append("read") }
            if c.properties.contains(.write) { props.append("write") }
            if c.properties.contains(.writeWithoutResponse) { props.append("writeNR") }
            if c.properties.contains(.notify) { props.append("notify") }
            if c.properties.contains(.indicate) { props.append("indicate") }
            emit("CHAR\t\(service.uuid.uuidString)\t\(c.uuid.uuidString)\t[\(props.joined(separator: ","))]")
            if c.properties.contains(.read) {
                peripheral.readValue(for: c)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let v = characteristic.value {
            emit("VALUE\t\(characteristic.uuid.uuidString)\t\(v.map { String(format: "%02x", $0) }.joined())")
        }
    }
}

let args = CommandLine.arguments
guard args.count > 2, let uuid = UUID(uuidString: args[1]) else {
    fputs("usage: inspect <peripheral-uuid> <outfile>\n", stderr)
    exit(1)
}
let ins = Inspector(targetUUID: uuid, outPath: args[2])
ins.start()
RunLoop.main.run()
