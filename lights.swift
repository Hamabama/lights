import Foundation
import CoreBluetooth

// MARK: - Config

let defaultDeviceUUID = UUID(uuidString: "2F5E43C7-2394-5F08-F9E5-443CBF82A1C5")!
let defaultDeviceName = "IOTBT3FA"
let FF01 = CBUUID(string: "FF01")
let FF02 = CBUUID(string: "FF02")
let FF11 = CBUUID(string: "FF11")
let FF22 = CBUUID(string: "FF22")

// MARK: - Logging / output

final class Runner {
    var lines: [String] = []
    var outPath: String = "/tmp/lights.out"
    func emit(_ s: String) {
        lines.append(s)
        print(s)
        fflush(stdout)
    }
    func finish(_ code: Int32) -> Never {
        try? lines.joined(separator: "\n").write(toFile: outPath, atomically: true, encoding: .utf8)
        exit(code)
    }
}

// MARK: - Frame helpers

func buildFrame(payload: [UInt8], seq: UInt8, family: UInt8 = 0x0A, bias: Int = 0) -> Data {
    let declared = payload.count + bias
    var bytes: [UInt8] = [0x00, seq, 0x80, 0x00,
                          UInt8((declared >> 8) & 0xFF), UInt8(declared & 0xFF),
                          UInt8((payload.count + 1) & 0xFF), family]
    bytes.append(contentsOf: payload)
    return Data(bytes)
}

func hex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

func hexToBytes(_ s: String) -> [UInt8]? {
    let clean = s.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "0x", with: "")
    guard clean.count % 2 == 0 else { return nil }
    var out: [UInt8] = []
    var idx = clean.startIndex
    while idx < clean.endIndex {
        let next = clean.index(idx, offsetBy: 2)
        guard let b = UInt8(clean[idx..<next], radix: 16) else { return nil }
        out.append(b)
        idx = next
    }
    return out
}

// MARK: - BLE controller

enum Action {
    case scan(TimeInterval)
    case probe
    case raw([[UInt8]], family: UInt8, bias: Int)
    case preset(name: String, frames: [[UInt8]], family: UInt8, verifyQuery: [UInt8]?)
}

struct Step {
    let payload: [UInt8]
    let family: UInt8
    let bias: Int
    let wait: TimeInterval
    let label: String
}

final class Controller: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    let runner: Runner
    let deviceUUID: UUID
    let deviceName: String
    let action: Action

    var central: CBCentralManager!
    var peripheral: CBPeripheral?
    var writeChar: CBCharacteristic?
    var notifyChars: Set<CBUUID> = []
    var ready = false
    var seq: UInt8 = 0
    var notifications: [(time: Date, data: Data)] = []
    var steps: [Step] = []
    var stepIndex = 0
    var finished = false
    var startTime = Date()

    init(runner: Runner, action: Action, deviceUUID: UUID, deviceName: String) {
        self.runner = runner
        self.action = action
        self.deviceUUID = deviceUUID
        self.deviceName = deviceName
        super.init()
    }

    func emit(_ s: String) { runner.emit(s) }
    func finish(_ code: Int32) -> Never {
        if finished { runner.finish(code) }
        finished = true
        runner.finish(code)
    }

    func start() {
        central = CBCentralManager(delegate: self, queue: nil)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            switch action {
            case .scan(let duration):
                emit("SCANNING\t\(Int(duration))s")
                central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
                Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { _ in
                    central.stopScan()
                    self.emit("DONE")
                    self.finish(0)
                }
            default:
                central.scanForPeripherals(withServices: nil, options: nil)
                Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { _ in
                    if self.peripheral == nil {
                        self.emit("ERROR\tdevice \(self.deviceName) not found in scan")
                        self.finish(4)
                    }
                }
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

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
        switch action {
        case .scan:
            let svcs = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map { $0.uuidString } ?? []
            let mfg = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data).map { hex($0) } ?? ""
            emit("DEVICE\t\(peripheral.identifier.uuidString)\t\(name.isEmpty ? "<no name>" : name)\tRSSI=\(RSSI)\tservices=\(svcs.joined(separator: ","))\tmfg=\(mfg)")
        default:
            if peripheral.identifier == deviceUUID || (!deviceName.isEmpty && name == deviceName) {
                central.stopScan()
                self.peripheral = peripheral
                peripheral.delegate = self
                emit("CONNECTING\t\(peripheral.identifier.uuidString)\t\(name)")
                Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { _ in
                    if !self.ready && !self.finished {
                        self.emit("ERROR\tconnect timeout")
                        self.finish(5)
                    }
                }
                central.connect(peripheral, options: nil)
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        emit("CONNECTED\t\(peripheral.identifier.uuidString)\t\(peripheral.name ?? "<no name>")")
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        emit("ERROR\tfailed to connect: \(error?.localizedDescription ?? "unknown")")
        finish(6)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if !finished {
            emit("DISCONNECTED\t\(error?.localizedDescription ?? "ok")")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let e = error { emit("ERROR\tservices: \(e.localizedDescription)") }
        let services = peripheral.services ?? []
        emit("SERVICES\t\(services.map { $0.uuid.uuidString }.joined(separator: ","))")
        for s in services {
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
            if c.uuid == FF01 {
                writeChar = c
            }
            if c.uuid == FF02 || c.uuid == FF22 {
                if !notifyChars.contains(c.uuid) {
                    notifyChars.insert(c.uuid)
                    peripheral.setNotifyValue(true, for: c)
                }
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let e = error {
            emit("NOTIFY_FAILED\t\(characteristic.uuid.uuidString)\t\(e.localizedDescription)")
        } else {
            emit("NOTIFY_ON\t\(characteristic.uuid.uuidString)")
        }
        if characteristic.uuid == FF02 && !ready {
            ready = true
            beginAction()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        let t = Date().timeIntervalSince(startTime)
        notifications.append((Date(), data))
        if let inner = unwrap(data) {
            emit(String(format: "RX\t%.2f\t%@\t%@\tinner=%@", t, characteristic.uuid.uuidString, hex(data), hex(inner)))
            decodeState(inner)
        } else {
            emit(String(format: "RX\t%.2f\t%@\t%@", t, characteristic.uuid.uuidString, hex(data)))
        }
    }

    func decodeState(_ inner: Data) {
        let b = [UInt8](inner)
        guard b.count >= 20, b[0] == 0xEA, b[1] == 0x81 else { return }
        let powerByte = b[6]
        let power = powerByte == 0x23 ? "on" : (powerByte == 0x24 ? "off" : String(format: "0x%02x", powerByte))
        let packed = (Int(b[11]) << 8) | Int(b[12])
        let hue = packed >> 7
        let sat = packed & 0x7F
        let bri = Int(b[13])
        let whiteBri = Int(b[15])
        let ledCount = Int(b[18])
        emit("STATE\tproduct=\(b[4])\tled_version=\(b[5])\tpower=\(power)\tmode=0x\(String(format: "%02x", b[7]))\tsub=0x\(String(format: "%02x", b[8]))\thue=\(hue)\tsat=\(sat)\tbri=\(bri)\twhite=\(whiteBri)\tleds=\(ledCount)\traw=\(hex(inner))")
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let e = error {
            emit("WRITE_ERR\t\(characteristic.uuid.uuidString)\t\(e.localizedDescription)")
        }
    }

    func unwrap(_ frame: Data) -> Data? {
        let b = [UInt8](frame)
        guard b.count >= 8, b[2] == 0x80, b[3] == 0x00 else { return nil }
        let payloadLen = Int(b[6]) - 1
        guard payloadLen >= 0, b.count >= 8 + payloadLen else { return nil }
        return Data(b[8..<(8 + payloadLen)])
    }

    // MARK: - Action sequencing

    func beginAction() {
        switch action {
        case .scan:
            break
        case .probe:
            emit("PROBING")
            let queries: [[UInt8]] = [
                [0xef, 0x01, 0x77],
                [0x81, 0x8a, 0x8b, 0x96],
                [0x81, 0x8a, 0x8b, 0x40],
                [0xea, 0x81, 0x8a, 0x8b],
            ]
            var s: [Step] = []
            for (qi, q) in queries.enumerated() {
                let qname = ["led-ble", "classic", "classic-iotbt", "extended"][qi]
                s.append(Step(payload: q, family: 0x0A, bias: 0, wait: 0.9, label: "raw:\(qname)"))
                s.append(Step(payload: q, family: 0x0A, bias: 0, wait: 0.9, label: "magichome2:\(qname)"))
                s.append(Step(payload: q, family: 0x0A, bias: 2, wait: 0.9, label: "magichome2+2:\(qname)"))
            }
            steps = s
            runNextStep()
        case .raw(let payloads, let family, let bias):
            steps = payloads.map { Step(payload: $0, family: family, bias: bias, wait: 1.0, label: "raw") }
            runNextStep()
        case .preset(let name, let frames, let family, let verifyQuery):
            var s = frames.map { Step(payload: $0, family: family, bias: 0, wait: 0.25, label: name) }
            if let q = verifyQuery {
                s.append(Step(payload: q, family: 0x0A, bias: 0, wait: 1.2, label: "state-query"))
            }
            steps = s
            runNextStep()
        }
    }

    func runNextStep() {
        guard stepIndex < steps.count else {
            emit("DONE")
            finish(0)
            return
        }
        let step = steps[stepIndex]
        let payloadHex = step.payload.map { String(format: "%02x", $0) }.joined()
        let frame = buildFrame(payload: step.payload, seq: seq, family: step.family, bias: step.bias)
        seq = seq &+ 1
        emit("TX\t\(step.label)\tframe=\(hex(frame))\tpayload=\(payloadHex)")
        write(frame)
        let myIndex = stepIndex
        stepIndex += 1
        Timer.scheduledTimer(withTimeInterval: step.wait, repeats: false) { _ in
            if self.stepIndex == myIndex + 1 && !self.finished {
                self.runNextStep()
            }
        }
    }

    func write(_ data: Data) {
        guard let p = peripheral, let c = writeChar else { return }
        let type: CBCharacteristicWriteType = c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        p.writeValue(data, for: c, type: type)
    }
}

// MARK: - Command builders (IOTBT segment-light family, e.g. product 173)

let stateQuery: [UInt8] = [0xEA, 0x81, 0x8A, 0x8B]

func hsvFromRGB(_ r: Int, _ g: Int, _ b: Int) -> (hue: Int, sat: Int) {
    let rf = Double(r) / 255.0, gf = Double(g) / 255.0, bf = Double(b) / 255.0
    let mx = max(rf, gf, bf), mn = min(rf, gf, bf)
    let d = mx - mn
    var h = 0.0
    if d > 0 {
        if mx == rf { h = ((gf - bf) / d).truncatingRemainder(dividingBy: 6) }
        else if mx == gf { h = (bf - rf) / d + 2 }
        else { h = (rf - gf) / d + 4 }
        h *= 60
        if h < 0 { h += 360 }
    }
    let s = mx == 0 ? 0.0 : d / mx
    return (Int(h.rounded()) % 360, Int((s * 100).rounded()))
}

func e1SegmentPayload(segments: Int, hue: Int, sat: Int, bri: Int) -> [UInt8] {
    let hueN = ((hue % 360) + 360) % 360
    let satN = max(0, min(100, sat))
    let briN = max(0, min(100, bri))
    let packed = (hueN << 7) | satN
    var out: [UInt8] = [0xE1, 0x03, 0x00, UInt8(segments & 0xFF), 0x00, 0x00, UInt8(segments & 0xFF)]
    let rec: [UInt8] = [0xA1, UInt8((packed >> 8) & 0xFF), UInt8(packed & 0xFF), UInt8(briN)]
    for _ in 0..<segments { out.append(contentsOf: rec) }
    return out
}

func powerPayload(on: Bool) -> [UInt8] {
    // 3B 23/24 00 00 00 00 00 <fade:3> <delay:2> <checksum>  (verified on product 173, family 0x0A)
    var p: [UInt8] = [0x3B, on ? 0x23 : 0x24, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    p.append(UInt8(p.reduce(0) { ($0 + Int($1)) } & 0xFF))
    return p
}

func whitePayload(brightness: Int) -> [UInt8] {
    // 3B B1 00 00 00 <cct=0> <bright> 00 00 1E 00 00 + checksum
    var p: [UInt8] = [0x3B, 0xB1, 0x00, 0x00, 0x00, 0x00, UInt8(max(0, min(100, brightness))), 0x00, 0x00, 0x1E, 0x00, 0x00]
    p.append(UInt8(p.reduce(0) { ($0 + Int($1)) } & 0xFF))
    return p
}

// MARK: - CLI

func parseHexArg(_ s: String) -> [UInt8] {
    return hexToBytes(s) ?? []
}

var args = Array(CommandLine.arguments.dropFirst())
var outPath = "/tmp/lights.out"
if let idx = args.firstIndex(of: "--out"), idx + 1 < args.count {
    outPath = args[idx + 1]
    args.removeSubrange(idx...(idx + 1))
}
var uuid = defaultDeviceUUID
var name = defaultDeviceName
if let idx = args.firstIndex(of: "--uuid"), idx + 1 < args.count, let u = UUID(uuidString: args[idx + 1]) {
    uuid = u
    args.removeSubrange(idx...(idx + 1))
}
var segments = 20
if let idx = args.firstIndex(of: "--segments"), idx + 1 < args.count, let n = Int(args[idx + 1]) {
    segments = max(1, min(255, n))
    args.removeSubrange(idx...(idx + 1))
}

let runner = Runner()
runner.outPath = outPath

guard let cmd = args.first else {
    runner.emit("usage: lights <scan|probe|state|on|off|rgb r g b [bri]|color h s bri|white bri|raw hex>")
    runner.finish(1)
}

func intArg(_ i: Int, _ fallback: Int? = nil) -> Int? {
    guard i < args.count, let v = Int(args[i]) else { return fallback }
    return v
}

var action: Action
switch cmd {
case "scan":
    let secs = args.count > 1 ? (Double(args[1]) ?? 10) : 10
    action = .scan(secs)
case "probe":
    action = .probe
case "state":
    action = .preset(name: "state", frames: [], family: 0x0A, verifyQuery: stateQuery)
case "on":
    action = .preset(name: "power-on", frames: [powerPayload(on: true)], family: 0x0A, verifyQuery: stateQuery)
case "off":
    action = .preset(name: "power-off", frames: [powerPayload(on: false)], family: 0x0A, verifyQuery: stateQuery)
case "rgb":
    guard let r = intArg(1), let g = intArg(2), let b = intArg(3) else {
        runner.emit("usage: lights rgb <r 0-255> <g 0-255> <b 0-255> [brightness 0-100]")
        runner.finish(1)
    }
    let bri = intArg(4, 100) ?? 100
    let hs = hsvFromRGB(max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
    let payload = e1SegmentPayload(segments: segments, hue: hs.hue, sat: hs.sat, bri: bri)
    runner.emit("INFO\trgb=(\(r),\(g),\(b)) brightness=\(bri) -> hue=\(hs.hue) sat=\(hs.sat) segments=\(segments)")
    action = .preset(name: "rgb", frames: [payload], family: 0x0A, verifyQuery: stateQuery)
case "color":
    guard let h = intArg(1), let s = intArg(2), let bri = intArg(3) else {
        runner.emit("usage: lights color <hue 0-359> <sat 0-100> <brightness 0-100>")
        runner.finish(1)
    }
    let payload = e1SegmentPayload(segments: segments, hue: h, sat: s, bri: bri)
    action = .preset(name: "color", frames: [payload], family: 0x0A, verifyQuery: stateQuery)
case "white":
    let bri = intArg(1, 100) ?? 100
    action = .preset(name: "white", frames: [whitePayload(brightness: bri)], family: 0x0A, verifyQuery: stateQuery)
case "raw":
    guard args.count > 1 else { runner.emit("usage: lights raw <hex> [--family 0x0a] [--bias 0]"); runner.finish(1) }
    let payload = parseHexArg(args[1])
    var family: UInt8 = 0x0A
    var bias = 0
    if let fi = args.firstIndex(of: "--family"), fi + 1 < args.count, let v = UInt8(args[fi + 1].replacingOccurrences(of: "0x", with: ""), radix: 16) {
        family = v
    }
    if let bi = args.firstIndex(of: "--bias"), bi + 1 < args.count, let v = Int(args[bi + 1]) {
        bias = v
    }
    action = .raw([payload], family: family, bias: bias)
default:
    runner.emit("ERROR\tunknown command: \(cmd)")
    runner.finish(1)
}

let controller = Controller(runner: runner, action: action, deviceUUID: uuid, deviceName: name)
controller.start()
RunLoop.main.run()
