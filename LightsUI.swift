import SwiftUI
import AppKit
import Combine
import CoreBluetooth

// MARK: - Constants

let targetUUID = UUID(uuidString: "2F5E43C7-2394-5F08-F9E5-443CBF82A1C5")!
let targetName = "IOTBT3FA"
let segmentCount = 20
let ff01UUID = CBUUID(string: "FF01")
let ff02UUID = CBUUID(string: "FF02")
let ff22UUID = CBUUID(string: "FF22")
let logPath = "/tmp/LightsControl.log"

func logLine(_ s: String) {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss.SSS"
    let line = "\(f.string(from: Date())) \(s)\n"
    guard let data = line.data(using: .utf8) else { return }
    if let h = FileHandle(forWritingAtPath: logPath) {
        h.seekToEndOfFile()
        h.write(data)
        h.closeFile()
    } else {
        try? data.write(to: URL(fileURLWithPath: logPath))
    }
}

// MARK: - Color helpers

func colorFromHSV(hue: Int, sat: Int, value: Double = 1.0) -> Color {
    let h = Double(((hue % 360) + 360) % 360) / 360.0
    let s = Double(max(0, min(100, sat))) / 100.0
    let v = max(0.0, min(1.0, value))
    let i = Int(h * 6.0)
    let f = h * 6.0 - Double(i)
    let p = v * (1.0 - s)
    let q = v * (1.0 - f * s)
    let t = v * (1.0 - (1.0 - f) * s)
    let r: Double, g: Double, b: Double
    switch i % 6 {
    case 0: (r, g, b) = (v, t, p)
    case 1: (r, g, b) = (q, v, p)
    case 2: (r, g, b) = (p, v, t)
    case 3: (r, g, b) = (p, q, v)
    case 4: (r, g, b) = (t, p, v)
    default: (r, g, b) = (v, p, q)
    }
    return Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
}

func hsvFromColor(_ color: Color) -> (hue: Int, sat: Int) {
    let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color).usingColorSpace(.deviceRGB) ?? NSColor.white
    let r = Double(ns.redComponent), g = Double(ns.greenComponent), b = Double(ns.blueComponent)
    let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
    var h = 0.0
    if d > 0 {
        if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
        else if mx == g { h = (b - r) / d + 2 }
        else { h = (r - g) / d + 4 }
        h *= 60
        if h < 0 { h += 360 }
    }
    let s = mx == 0 ? 0.0 : d / mx
    return (Int(h.rounded()) % 360, Int((s * 100).rounded()))
}

// MARK: - Models

struct SegmentColor {
    var hue: Int
    var sat: Int
}

struct Swatch: Identifiable {
    let id: String
    let hue: Int
    let sat: Int
    var color: Color { colorFromHSV(hue: hue, sat: sat) }
}

let swatches: [Swatch] = [
    Swatch(id: "Red", hue: 0, sat: 100),
    Swatch(id: "Orange", hue: 30, sat: 100),
    Swatch(id: "Yellow", hue: 55, sat: 100),
    Swatch(id: "Green", hue: 120, sat: 100),
    Swatch(id: "Cyan", hue: 185, sat: 100),
    Swatch(id: "Blue", hue: 215, sat: 100),
    Swatch(id: "Purple", hue: 275, sat: 100),
    Swatch(id: "Pink", hue: 325, sat: 100),
    Swatch(id: "Warm White", hue: 35, sat: 25),
    Swatch(id: "Cool White", hue: 205, sat: 8),
]

struct Scenario: Identifiable {
    let id: String
    let name: String
    let icon: String
    let tint: Color
    let segments: [SegmentColor]
    let uniform: Bool
}

func uniformSegments(_ hue: Int, _ sat: Int) -> [SegmentColor] {
    Array(repeating: SegmentColor(hue: hue, sat: sat), count: segmentCount)
}

let scenarios: [Scenario] = [
    Scenario(id: "redgreen", name: "Red & Green", icon: "gift.fill",
             tint: Color(red: 0.95, green: 0.25, blue: 0.25),
             segments: (0..<segmentCount).map {
                 $0 % 2 == 0 ? SegmentColor(hue: 0, sat: 100) : SegmentColor(hue: 120, sat: 100)
             }, uniform: false),
    Scenario(id: "rainbow", name: "Rainbow", icon: "rainbow",
             tint: Color(red: 0.75, green: 0.45, blue: 1.0),
             segments: (0..<segmentCount).map { SegmentColor(hue: $0 * 18, sat: 100) }, uniform: false),
    Scenario(id: "warm", name: "Warm White", icon: "sun.max.fill",
             tint: Color(red: 1.0, green: 0.72, blue: 0.4),
             segments: uniformSegments(30, 20), uniform: true),
    Scenario(id: "cool", name: "Cool White", icon: "snowflake",
             tint: Color(red: 0.65, green: 0.85, blue: 1.0),
             segments: uniformSegments(205, 8), uniform: true),
    Scenario(id: "ocean", name: "Ocean", icon: "water.waves",
             tint: Color(red: 0.2, green: 0.75, blue: 1.0),
             segments: (0..<segmentCount).map { SegmentColor(hue: 185 + ($0 % 4) * 10, sat: 90) }, uniform: false),
    Scenario(id: "candle", name: "Candle", icon: "flame.fill",
             tint: Color(red: 1.0, green: 0.6, blue: 0.2),
             segments: uniformSegments(25, 75), uniform: true),
]

struct HSVColor {
    var hue: Int
    var sat: Int
    var value: Int
}

struct AnimationPreset: Identifiable {
    let id: String
    let name: String
    let icon: String
    let tint: Color
    let model: Int
    let modelExpand: Int
    let direction: Int
    let density: Int
    let colors: [HSVColor]
}

// Native E1 01 "Symphony" animations (palettes from the Surplife app's scene list).
let animations: [AnimationPreset] = [
    AnimationPreset(id: "xmas1", name: "Christmas", icon: "gift.fill",
                    tint: Color(red: 0.95, green: 0.3, blue: 0.3),
                    model: 3, modelExpand: 0, direction: 1, density: 100,
                    colors: [HSVColor(hue: 0, sat: 100, value: 100),
                             HSVColor(hue: 51, sat: 100, value: 100),
                             HSVColor(hue: 119, sat: 100, value: 100),
                             HSVColor(hue: 205, sat: 100, value: 100),
                             HSVColor(hue: 266, sat: 100, value: 100)]),
    AnimationPreset(id: "party", name: "Party", icon: "party.popper.fill",
                    tint: Color(red: 1.0, green: 0.55, blue: 0.2),
                    model: 3, modelExpand: 0, direction: 1, density: 100,
                    colors: [HSVColor(hue: 24, sat: 100, value: 100),
                             HSVColor(hue: 60, sat: 100, value: 100),
                             HSVColor(hue: 180, sat: 100, value: 100),
                             HSVColor(hue: 217, sat: 100, value: 100),
                             HSVColor(hue: 300, sat: 100, value: 100)]),
    AnimationPreset(id: "fireworks", name: "Fireworks", icon: "sparkles",
                    tint: Color(red: 1.0, green: 0.8, blue: 0.3),
                    model: 16, modelExpand: 0, direction: 1, density: 100,
                    colors: [HSVColor(hue: 0, sat: 100, value: 100),
                             HSVColor(hue: 60, sat: 100, value: 100),
                             HSVColor(hue: 120, sat: 100, value: 100),
                             HSVColor(hue: 180, sat: 100, value: 100),
                             HSVColor(hue: 296, sat: 100, value: 100),
                             HSVColor(hue: 0, sat: 0, value: 100)]),
    AnimationPreset(id: "aurora", name: "Northern Lights", icon: "wind",
                    tint: Color(red: 0.3, green: 0.95, blue: 0.6),
                    model: 2, modelExpand: 0, direction: 1, density: 100,
                    colors: [HSVColor(hue: 225, sat: 100, value: 100),
                             HSVColor(hue: 191, sat: 100, value: 100),
                             HSVColor(hue: 143, sat: 100, value: 100)]),
    AnimationPreset(id: "twinkle", name: "Twinkle", icon: "star.fill",
                    tint: Color(red: 0.95, green: 0.95, blue: 1.0),
                    model: 12, modelExpand: 1, direction: 1, density: 100,
                    colors: [HSVColor(hue: 0, sat: 0, value: 100),
                             HSVColor(hue: 0, sat: 0, value: 0),
                             HSVColor(hue: 0, sat: 0, value: 100),
                             HSVColor(hue: 0, sat: 0, value: 0),
                             HSVColor(hue: 0, sat: 0, value: 0)]),
    AnimationPreset(id: "candycane", name: "Candy Cane", icon: "arrow.triangle.2.circlepath",
                    tint: Color(red: 1.0, green: 0.45, blue: 0.45),
                    model: 6, modelExpand: 0, direction: 1, density: 100,
                    colors: [HSVColor(hue: 0, sat: 100, value: 100),
                             HSVColor(hue: 60, sat: 100, value: 100),
                             HSVColor(hue: 0, sat: 100, value: 100),
                             HSVColor(hue: 60, sat: 100, value: 100),
                             HSVColor(hue: 0, sat: 100, value: 100),
                             HSVColor(hue: 60, sat: 100, value: 100),
                             HSVColor(hue: 0, sat: 100, value: 100),
                             HSVColor(hue: 60, sat: 100, value: 100)]),
    AnimationPreset(id: "rainbowflow", name: "Rainbow Flow", icon: "drop.fill",
                    tint: Color(red: 0.55, green: 0.6, blue: 1.0),
                    model: 5, modelExpand: 0, direction: 1, density: 100,
                    colors: [HSVColor(hue: 0, sat: 100, value: 100),
                             HSVColor(hue: 60, sat: 100, value: 100),
                             HSVColor(hue: 120, sat: 100, value: 100),
                             HSVColor(hue: 180, sat: 100, value: 100),
                             HSVColor(hue: 240, sat: 100, value: 100),
                             HSVColor(hue: 300, sat: 100, value: 100)]),
    AnimationPreset(id: "breathe", name: "Breathe", icon: "lungs.fill",
                    tint: Color(red: 0.45, green: 0.9, blue: 0.7),
                    model: 9, modelExpand: 0, direction: 1, density: 100,
                    colors: [HSVColor(hue: 136, sat: 100, value: 100),
                             HSVColor(hue: 175, sat: 100, value: 80),
                             HSVColor(hue: 61, sat: 96, value: 100)]),
    // Custom palettes authored for these lights (motion models: 3 streamer, 1 wave,
    // 2 meteor, 12 twinkling stars with modelExpand=1).
    AnimationPreset(id: "fireice", name: "Fire & Ice", icon: "thermometer.sun.fill",
                    tint: Color(red: 0.45, green: 0.75, blue: 1.0),
                    model: 3, modelExpand: 0, direction: 1, density: 100,
                    colors: [HSVColor(hue: 205, sat: 100, value: 100),
                             HSVColor(hue: 190, sat: 70, value: 100),
                             HSVColor(hue: 0, sat: 0, value: 100),
                             HSVColor(hue: 35, sat: 100, value: 100),
                             HSVColor(hue: 10, sat: 100, value: 100)]),
    AnimationPreset(id: "sunset", name: "Sunset", icon: "sunset.fill",
                    tint: Color(red: 1.0, green: 0.45, blue: 0.45),
                    model: 1, modelExpand: 0, direction: 1, density: 100,
                    colors: [HSVColor(hue: 280, sat: 100, value: 100),
                             HSVColor(hue: 320, sat: 90, value: 100),
                             HSVColor(hue: 15, sat: 100, value: 100),
                             HSVColor(hue: 42, sat: 100, value: 100)]),
    AnimationPreset(id: "galaxy", name: "Galaxy", icon: "moon.stars.fill",
                    tint: Color(red: 0.65, green: 0.5, blue: 1.0),
                    model: 2, modelExpand: 0, direction: 1, density: 100,
                    colors: [HSVColor(hue: 250, sat: 100, value: 100),
                             HSVColor(hue: 285, sat: 85, value: 100),
                             HSVColor(hue: 320, sat: 70, value: 100),
                             HSVColor(hue: 210, sat: 25, value: 100)]),
    AnimationPreset(id: "snowfall", name: "Snowfall", icon: "cloud.snow.fill",
                    tint: Color(red: 0.7, green: 0.88, blue: 1.0),
                    model: 12, modelExpand: 1, direction: 1, density: 100,
                    colors: [HSVColor(hue: 210, sat: 20, value: 100),
                             HSVColor(hue: 0, sat: 0, value: 100),
                             HSVColor(hue: 0, sat: 0, value: 0),
                             HSVColor(hue: 210, sat: 20, value: 100),
                             HSVColor(hue: 0, sat: 0, value: 0),
                             HSVColor(hue: 0, sat: 0, value: 100),
                             HSVColor(hue: 0, sat: 0, value: 0)]),
]

// MARK: - Protocol builders

func powerPayload(_ on: Bool) -> [UInt8] {
    var p: [UInt8] = [0x3B, on ? 0x23 : 0x24, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    p.append(UInt8(p.reduce(0) { ($0 + Int($1)) } & 0xFF))
    return p
}

func patternPayload(segments: [SegmentColor], brightness: Int) -> [UInt8] {
    let n = segments.count
    let bri = UInt8(max(1, min(100, brightness)))
    var out: [UInt8] = [0xE1, 0x03, 0x00, UInt8(n & 0xFF), 0x00, 0x00, UInt8(n & 0xFF)]
    out.reserveCapacity(7 + n * 4)
    for s in segments {
        let h = ((s.hue % 360) + 360) % 360
        let sat = max(0, min(100, s.sat))
        let packed = (h << 7) | sat
        out.append(contentsOf: [0xA1, UInt8((packed >> 8) & 0xFF), UInt8(packed & 0xFF), bri])
    }
    return out
}

func animationPayload(_ anim: AnimationPreset, brightness: Int, speed: Int) -> [UInt8] {
    // E1 01 <preview 00> <brightness> <model> <modelExpand> <direction> <density> <speed> 00
    //       <background A1 00 00 00> <count> <count x A1 hs_hi hs_lo value>
    let bri = UInt8(max(1, min(100, brightness)))
    let spd = UInt8(max(1, min(100, speed)))
    var out: [UInt8] = [0xE1, 0x01, 0x00, bri,
                        UInt8(anim.model & 0xFF), UInt8(anim.modelExpand & 0xFF),
                        UInt8(anim.direction & 0xFF), UInt8(anim.density & 0xFF),
                        spd, 0x00]
    out.append(contentsOf: [0xA1, 0x00, 0x00, 0x00])
    out.append(UInt8(anim.colors.count))
    for c in anim.colors {
        let h = max(0, min(359, c.hue))
        let s = max(0, min(100, c.sat))
        let v = max(0, min(100, c.value))
        let packed = (h << 7) | s
        out.append(contentsOf: [0xA1, UInt8((packed >> 8) & 0xFF), UInt8(packed & 0xFF), UInt8(v)])
    }
    return out
}

// MARK: - Connection status

enum ConnectionStatus: Equatable {
    case bluetoothOff, scanning, connecting, connected, disconnected

    var label: String {
        switch self {
        case .bluetoothOff: return "Bluetooth off"
        case .scanning: return "Searching…"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .disconnected: return "Disconnected"
        }
    }

    var color: Color {
        switch self {
        case .connected: return Color(red: 0.25, green: 0.85, blue: 0.45)
        case .scanning, .connecting: return Color(red: 1.0, green: 0.75, blue: 0.25)
        case .disconnected, .bluetoothOff: return Color(red: 1.0, green: 0.35, blue: 0.35)
        }
    }
}

// MARK: - BLE controller

final class LightController: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var status: ConnectionStatus = .scanning
    @Published var isOn = false
    @Published var brightness: Double = 50
    @Published var animationSpeed: Double = 80
    @Published var pickerColor: Color = colorFromHSV(hue: 0, sat: 100)
    @Published var activeScenario: String? = nil
    @Published var activeSwatch: String? = nil
    @Published var activeAnimation: String? = nil
    @Published var message: String? = nil

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyReady = false
    private var seq: UInt8 = 0
    private var initialSyncDone = false
    private var dragging = false

    private var segments: [SegmentColor] = uniformSegments(0, 100)
    private var currentBrightness = 50
    private var suppressUntil = Date.distantPast
    private var lastEffectTX = Date.distantPast

    private var scanTimeout: Timer?
    private var syncTimer: Timer?
    private var verifyWork: DispatchWorkItem?
    private var retryWork: DispatchWorkItem?
    private var trailingEffectWork: DispatchWorkItem?

    private var currentSpeed: Int {
        max(1, min(100, Int(animationSpeed.rounded())))
    }

    private var activeAnimationPreset: AnimationPreset? {
        guard let id = activeAnimation else { return nil }
        return animations.first { $0.id == id }
    }

    override init() {
        if let savedBri = UserDefaults.standard.object(forKey: "LightsControl.brightness") as? Double {
            let clamped = max(1, min(100, savedBri))
            brightness = clamped
            currentBrightness = Int(clamped.rounded())
        }
        if let savedSpeed = UserDefaults.standard.object(forKey: "LightsControl.animationSpeed") as? Double {
            animationSpeed = max(1, min(100, savedSpeed))
        }
        super.init()
        logLine("init")
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: Central manager delegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        logLine("central state \(central.state.rawValue)")
        switch central.state {
        case .poweredOn:
            if let p = peripheral {
                connectPeripheral(p)
            } else {
                beginScan()
            }
        case .poweredOff:
            status = .bluetoothOff
            message = "Bluetooth is turned off."
        case .unauthorized:
            status = .bluetoothOff
            message = "Bluetooth permission denied. Allow access in System Settings."
        case .unsupported:
            status = .bluetoothOff
            message = "Bluetooth is not supported on this Mac."
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
        if peripheral.identifier == targetUUID || name == targetName {
            logLine("discovered \(name) \(peripheral.identifier.uuidString)")
            scanTimeout?.invalidate()
            connectPeripheral(peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        logLine("connected")
        retryWork?.cancel()
        status = .connecting
        message = nil
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        logLine("failed to connect: \(error?.localizedDescription ?? "unknown")")
        self.peripheral = nil
        notifyReady = false
        writeChar = nil
        status = .disconnected
        message = "Connection failed — retrying…"
        scheduleRetry(after: 1.2)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        logLine("disconnected: \(error?.localizedDescription ?? "ok")")
        notifyReady = false
        writeChar = nil
        initialSyncDone = false
        syncTimer?.invalidate()
        trailingEffectWork?.cancel()
        if status != .bluetoothOff {
            status = .disconnected
            message = "Connection lost — reconnecting…"
            scheduleRetry(after: 1.0)
        }
    }

    // MARK: Peripheral delegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let e = error { logLine("discoverServices error: \(e.localizedDescription)") }
        for s in peripheral.services ?? [] {
            peripheral.discoverCharacteristics(nil, for: s)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let e = error { logLine("discoverCharacteristics error: \(e.localizedDescription)") }
        for c in service.characteristics ?? [] {
            if c.uuid == ff01UUID { writeChar = c }
            if c.uuid == ff02UUID || c.uuid == ff22UUID {
                peripheral.setNotifyValue(true, for: c)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let e = error {
            logLine("notify state error \(characteristic.uuid.uuidString): \(e.localizedDescription)")
            return
        }
        logLine("notify ready \(characteristic.uuid.uuidString)")
        if characteristic.uuid == ff02UUID && !notifyReady {
            notifyReady = true
            becomeReady()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == ff02UUID, let outer = characteristic.value, let inner = unwrap(outer) else { return }
        guard inner.count >= 20, inner[0] == 0xEA, inner[1] == 0x81 else { return }
        let deviceOn = inner[6] == 0x23
        let mode = Int(inner[7])
        let sub = Int(inner[8])
        let stateSpeed = Int(inner[9])
        let packed = (Int(inner[11]) << 8) | Int(inner[12])
        let hue = packed >> 7
        let sat = packed & 0x7F
        let bri = Int(inner[13])
        if Date() < suppressUntil {
            logLine("state ignored (suppressed) on=\(deviceOn) hue=\(hue) sat=\(sat) bri=\(bri)")
            return
        }
        applyDeviceState(on: deviceOn, bri: bri, hue: hue, sat: sat,
                         mode: mode, sub: sub, speed: stateSpeed)
    }

    // MARK: Connection flow

    func reconnect() {
        guard central.state == .poweredOn, status != .connected else { return }
        message = nil
        logLine("manual reconnect")
        retryWork?.cancel()
        central.stopScan()
        if let p = peripheral {
            connectPeripheral(p)
        } else {
            beginScan()
        }
    }

    private func beginScan() {
        guard central.state == .poweredOn else { return }
        scanTimeout?.invalidate()
        status = .scanning
        message = nil
        logLine("scanning")
        central.stopScan()
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        let t = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            guard let self = self, self.status == .scanning else { return }
            self.central.stopScan()
            self.status = .disconnected
            self.message = "Lights not found. Make sure they are powered on and nearby."
            logLine("scan timeout")
        }
        scanTimeout = t
    }

    private func connectPeripheral(_ p: CBPeripheral) {
        scanTimeout?.invalidate()
        retryWork?.cancel()
        central.stopScan()
        peripheral = p
        p.delegate = self
        status = .connecting
        message = nil
        logLine("connecting \(p.identifier.uuidString)")
        central.connect(p, options: nil)
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, self.status == .connecting else { return }
            logLine("connect timeout")
            self.central.cancelPeripheralConnection(p)
            self.peripheral = nil
            self.status = .disconnected
            self.message = "Could not connect. Tap retry."
        }
        retryWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0, execute: w)
    }

    private func scheduleRetry(after delay: TimeInterval) {
        retryWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, self.status != .connected else { return }
            self.beginScan()
        }
        retryWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func becomeReady() {
        logLine("becomeReady")
        status = .connected
        message = nil
        initialSyncDone = false
        suppressUntil = .distantPast
        seq = 0
        syncTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            guard let self = self, self.status == .connected else { return }
            if Date() >= self.suppressUntil && !self.dragging {
                self.sendStateQuery()
            }
        }
        syncTimer = t
        sendStateQuery()
    }

    // MARK: Device state

    private func applyDeviceState(on deviceOn: Bool, bri: Int, hue: Int, sat: Int,
                                  mode: Int, sub: Int, speed: Int) {
        logLine("state applied on=\(deviceOn) mode=0x\(String(format: "%02x", mode)) sub=\(sub) hue=\(hue) sat=\(sat) bri=\(bri)")
        let clampedBri = max(1, min(100, bri))
        if !initialSyncDone {
            initialSyncDone = true
            isOn = deviceOn
            activeScenario = nil
            activeSwatch = nil
            activeAnimation = nil
            if mode == 0x24 {
                // Static color mode: device reports the real brightness/hue/sat.
                brightness = Double(clampedBri)
                currentBrightness = clampedBri
                UserDefaults.standard.set(brightness, forKey: "LightsControl.brightness")
                segments = uniformSegments(hue, sat)
                pickerColor = colorFromHSV(hue: hue, sat: sat)
            } else if mode == 0x25 && (1...102).contains(sub) {
                // Animation mode: state reports the animation model, not its brightness.
                if let anim = animationFromState(model: sub, hue: hue, sat: sat) {
                    activeAnimation = anim.id
                }
                animationSpeed = Double(max(1, min(100, speed > 0 ? speed : 80)))
                UserDefaults.standard.set(animationSpeed, forKey: "LightsControl.animationSpeed")
            }
            return
        }
        isOn = deviceOn
        // Never let state overwrite brightness while animating: the lamp reports the
        // palette value (usually 100), not the animation brightness we sent.
        if deviceOn && !dragging && mode == 0x24 && activeAnimation == nil {
            currentBrightness = clampedBri
            if abs(brightness - Double(clampedBri)) > 0.5 {
                brightness = Double(clampedBri)
                UserDefaults.standard.set(brightness, forKey: "LightsControl.brightness")
            }
        }
    }

    private func animationFromState(model: Int, hue: Int, sat: Int) -> AnimationPreset? {
        let candidates = animations.filter { $0.model == model }
        return candidates.first { anim in
            guard let first = anim.colors.first else { return false }
            return abs(first.hue - hue) <= 3 && abs(first.sat - sat) <= 2
        } ?? candidates.first
    }

    // MARK: Framing

    private func makeFrame(_ payload: [UInt8]) -> Data {
        var bytes: [UInt8] = [0x00, seq, 0x80, 0x00,
                              UInt8((payload.count >> 8) & 0xFF), UInt8(payload.count & 0xFF),
                              UInt8((payload.count + 1) & 0xFF), 0x0A]
        bytes.append(contentsOf: payload)
        seq = seq &+ 1
        return Data(bytes)
    }

    private func unwrap(_ frame: Data) -> [UInt8]? {
        let b = [UInt8](frame)
        guard b.count >= 8, b[2] == 0x80, b[3] == 0x00 else { return nil }
        let payloadLen = Int(b[6]) - 1
        guard payloadLen >= 0, b.count >= 8 + payloadLen else { return nil }
        return Array(b[8..<(8 + payloadLen)])
    }

    private func sendCommand(_ payload: [UInt8], label: String) {
        guard status == .connected, let p = peripheral, let c = writeChar else { return }
        let frame = makeFrame(payload)
        suppressUntil = Date().addingTimeInterval(0.45)
        p.writeValue(frame, for: c, type: .withoutResponse)
        logLine("TX \(label) len=\(payload.count)")
        scheduleVerify()
    }

    private func sendStateQuery() {
        guard status == .connected, let p = peripheral, let c = writeChar else { return }
        let frame = makeFrame([0xEA, 0x81, 0x8A, 0x8B])
        p.writeValue(frame, for: c, type: .withoutResponse)
    }

    private func scheduleVerify() {
        verifyWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, self.status == .connected else { return }
            self.sendStateQuery()
        }
        verifyWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: w)
    }

    // MARK: User actions

    func togglePower() {
        guard status == .connected else { return }
        if isOn {
            isOn = false
            trailingEffectWork?.cancel()
            sendCommand(powerPayload(false), label: "power-off")
        } else {
            isOn = true
            sendCommand(powerPayload(true), label: "power-on")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
                guard let self = self, self.isOn, self.status == .connected else { return }
                self.sendNow()
            }
        }
    }

    func setBrightness(_ value: Double) {
        brightness = value
        currentBrightness = max(1, min(100, Int(value.rounded())))
        UserDefaults.standard.set(value, forKey: "LightsControl.brightness")
        guard isOn, status == .connected else { return }
        throttledEffectSend()
    }

    func brightnessEditingChanged(_ editing: Bool) {
        dragging = editing
        if !editing && isOn && status == .connected {
            sendNow()
        }
    }

    func setAnimationSpeed(_ value: Double) {
        animationSpeed = value
        UserDefaults.standard.set(value, forKey: "LightsControl.animationSpeed")
        guard isOn, activeAnimation != nil, status == .connected else { return }
        throttledEffectSend()
    }

    func setColorFromPicker(_ color: Color) {
        pickerColor = color
        activeScenario = nil
        activeSwatch = nil
        activeAnimation = nil
        let hs = hsvFromColor(color)
        segments = uniformSegments(hs.hue, hs.sat)
        guard isOn, status == .connected else { return }
        throttledEffectSend()
    }

    func applySwatch(_ s: Swatch) {
        guard status == .connected else { return }
        activeSwatch = s.id
        activeScenario = nil
        activeAnimation = nil
        segments = uniformSegments(s.hue, s.sat)
        pickerColor = s.color
        if !isOn {
            isOn = true
            sendCommand(powerPayload(true), label: "power-on")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
                guard let self = self, self.isOn, self.status == .connected else { return }
                self.sendNow()
            }
        } else {
            sendNow()
        }
    }

    func applyScenario(_ sc: Scenario) {
        guard status == .connected else { return }
        segments = sc.segments
        activeScenario = sc.id
        activeSwatch = nil
        activeAnimation = nil
        if sc.uniform, let first = sc.segments.first {
            pickerColor = colorFromHSV(hue: first.hue, sat: first.sat)
        }
        if !isOn {
            isOn = true
            sendCommand(powerPayload(true), label: "power-on")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
                guard let self = self, self.isOn, self.status == .connected else { return }
                self.sendNow()
            }
        } else {
            sendNow()
        }
    }

    func applyAnimation(_ anim: AnimationPreset) {
        guard status == .connected else { return }
        activeAnimation = anim.id
        activeScenario = nil
        activeSwatch = nil
        if !isOn {
            isOn = true
            sendCommand(powerPayload(true), label: "power-on")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
                guard let self = self, self.isOn, self.status == .connected else { return }
                self.sendNow()
            }
        } else {
            sendNow()
        }
    }

    private func throttledEffectSend() {
        guard isOn, status == .connected else { return }
        let now = Date()
        if now.timeIntervalSince(lastEffectTX) >= 0.08 {
            trailingEffectWork?.cancel()
            lastEffectTX = now
            sendCurrentEffect()
        } else {
            trailingEffectWork?.cancel()
            let w = DispatchWorkItem { [weak self] in
                guard let self = self, self.isOn, self.status == .connected else { return }
                self.lastEffectTX = Date()
                self.sendCurrentEffect()
            }
            trailingEffectWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: w)
        }
    }

    private func sendNow() {
        trailingEffectWork?.cancel()
        lastEffectTX = Date()
        sendCurrentEffect()
    }

    private func sendCurrentEffect() {
        guard status == .connected, isOn else { return }
        if let anim = activeAnimationPreset {
            let payload = animationPayload(anim, brightness: currentBrightness, speed: currentSpeed)
            sendCommand(payload, label: "anim(\(anim.name) bri=\(currentBrightness) spd=\(currentSpeed))")
        } else {
            let payload = patternPayload(segments: segments, brightness: currentBrightness)
            sendCommand(payload, label: "pattern(\(segments.count)seg bri=\(currentBrightness))")
        }
    }
}

// MARK: - SwiftUI

struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }
}

struct ContentView: View {
    @EnvironmentObject var vm: LightController
    @State private var effectTab = 0

    private let gridColumns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.10, green: 0.11, blue: 0.16),
                         Color(red: 0.05, green: 0.05, blue: 0.09)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 14) {
                header
                if let msg = vm.message {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(msg)
                        Spacer()
                    }
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
                powerCard
                brightnessCard
                colorCard
                effectsCard
            }
            .padding(20)
        }
        .frame(width: 420)
        .preferredColorScheme(.dark)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Christmas Lights")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                Text("IOTBT3FA · 20 LEDs")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                Circle()
                    .fill(vm.status.color)
                    .frame(width: 7, height: 7)
                    .shadow(color: vm.status.color.opacity(0.7), radius: 4)
                Text(vm.status.label)
                    .font(.system(size: 12, weight: .semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))

            if vm.status != .connected {
                Button { vm.reconnect() } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white.opacity(0.09)))
                }
                .buttonStyle(.plain)
                .help("Reconnect")
            }
        }
    }

    // MARK: Power

    private var powerCard: some View {
        Button { vm.togglePower() } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(vm.isOn
                              ? LinearGradient(colors: [Color(red: 1.0, green: 0.80, blue: 0.35),
                                                        Color(red: 1.0, green: 0.50, blue: 0.20)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
                              : LinearGradient(colors: [Color.white.opacity(0.16),
                                                        Color.white.opacity(0.08)],
                                               startPoint: .top, endPoint: .bottom))
                        .frame(width: 52, height: 52)
                    Image(systemName: "power")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                }
                .shadow(color: vm.isOn ? Color.orange.opacity(0.5) : .clear, radius: 10)

                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.isOn ? "Lights On" : "Lights Off")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                    Text(vm.isOn ? "Tap to switch off" : "Tap to switch on")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .buttonStyle(.plain)
        .card()
        .disabled(vm.status != .connected)
        .opacity(vm.status == .connected ? 1 : 0.5)
    }

    // MARK: Brightness

    private var brightnessCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label {
                    Text("Brightness").font(.system(size: 14, weight: .semibold))
                } icon: {
                    Image(systemName: "sun.max.fill").foregroundStyle(.yellow)
                }
                Spacer()
                Text("\(Int(vm.brightness.rounded()))%")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.yellow)
            }
            HStack(spacing: 10) {
                Image(systemName: "sun.min")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(get: { vm.brightness }, set: { vm.setBrightness($0) }),
                    in: 1...100,
                    onEditingChanged: { vm.brightnessEditingChanged($0) }
                )
                .tint(.yellow)
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.yellow)
            }
        }
        .card()
        .disabled(vm.status != .connected || !vm.isOn)
        .opacity((vm.status == .connected && vm.isOn) ? 1 : 0.45)
    }

    // MARK: Color

    private var colorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label {
                    Text("Color").font(.system(size: 14, weight: .semibold))
                } icon: {
                    Image(systemName: "paintpalette.fill").foregroundStyle(.pink)
                }
                Spacer()
                ColorPicker(
                    "",
                    selection: Binding(get: { vm.pickerColor }, set: { vm.setColorFromPicker($0) }),
                    supportsOpacity: false
                )
                .labelsHidden()
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 10) {
                ForEach(swatches) { s in
                    Button { vm.applySwatch(s) } label: {
                        Circle()
                            .fill(s.color)
                            .frame(width: 34, height: 34)
                            .overlay(
                                Circle().stroke(
                                    Color.white.opacity(vm.activeSwatch == s.id ? 0.95 : 0.18),
                                    lineWidth: vm.activeSwatch == s.id ? 2.5 : 1
                                )
                            )
                            .shadow(color: s.color.opacity(0.45), radius: vm.activeSwatch == s.id ? 6 : 0)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .help(s.id)
                }
            }
        }
        .card()
        .disabled(vm.status != .connected)
        .opacity(vm.status == .connected ? 1 : 0.45)
    }

    // MARK: Effects (Scenarios / Animations)

    private func effectButton(name: String, icon: String, tint: Color, selected: Bool,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 22)
                Text(name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? tint.opacity(0.22) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(selected ? tint.opacity(0.85) : Color.white.opacity(0.08), lineWidth: 1.2)
            )
        }
        .buttonStyle(.plain)
    }

    private func tabButton(_ title: String, _ tag: Int) -> some View {
        Button { effectTab = tag } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(effectTab == tag ? Color.white.opacity(0.16) : Color.clear)
                )
                .foregroundStyle(effectTab == tag ? Color.primary : Color.secondary)
        }
        .buttonStyle(.plain)
    }

    private var speedControl: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Speed").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(vm.animationSpeed.rounded()))%")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.cyan)
            }
            HStack(spacing: 10) {
                Image(systemName: "tortoise.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(get: { vm.animationSpeed }, set: { vm.setAnimationSpeed($0) }),
                    in: 1...100
                )
                .tint(.cyan)
                Image(systemName: "hare.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.cyan)
            }
        }
    }

    private var effectsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label {
                    Text("Effects").font(.system(size: 14, weight: .semibold))
                } icon: {
                    Image(systemName: "sparkles").foregroundStyle(.cyan)
                }
                Spacer()
                HStack(spacing: 4) {
                    tabButton("Scenarios", 0)
                    tabButton("Animations", 1)
                }
                .padding(3)
                .background(Capsule().fill(Color.white.opacity(0.07)))
            }

            Group {
                if effectTab == 0 {
                    VStack(alignment: .leading, spacing: 10) {
                        LazyVGrid(columns: gridColumns, spacing: 10) {
                            ForEach(scenarios) { sc in
                                effectButton(name: sc.name, icon: sc.icon, tint: sc.tint,
                                             selected: vm.isOn && vm.activeScenario == sc.id) {
                                    vm.applyScenario(sc)
                                }
                            }
                        }
                        Text("Brightness is kept across every mode and effect.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        LazyVGrid(columns: gridColumns, spacing: 8) {
                            ForEach(animations) { anim in
                                effectButton(name: anim.name, icon: anim.icon, tint: anim.tint,
                                             selected: vm.isOn && vm.activeAnimation == anim.id) {
                                    vm.applyAnimation(anim)
                                }
                            }
                        }
                        speedControl
                    }
                }
            }
            .frame(minHeight: 308, alignment: .topLeading)
        }
        .card()
        .disabled(vm.status != .connected)
        .opacity(vm.status == .connected ? 1 : 0.45)
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct LightsControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var controller = LightController()

    var body: some Scene {
        WindowGroup("Lights Control") {
            ContentView()
                .environmentObject(controller)
        }
        .windowResizability(.contentSize)
    }
}
