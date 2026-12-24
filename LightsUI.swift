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
    /// Per-segment brightness 0-100, scaled by the master brightness when sent.
    var value: Int = 100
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

// MARK: - Software-rendered animations (streamed as E1 03 frames)

struct SoftwareAnimation: Identifiable {
    let id: String
    let name: String
    let icon: String
    let tint: Color
}

let softwareAnimations: [SoftwareAnimation] = [
    SoftwareAnimation(id: "rainbowwave", name: "Rainbow Wave", icon: "rainbow",
                      tint: Color(red: 0.75, green: 0.45, blue: 1.0)),
    SoftwareAnimation(id: "comet", name: "Comet", icon: "sparkle",
                      tint: Color(red: 0.4, green: 0.85, blue: 1.0)),
    SoftwareAnimation(id: "knight", name: "Knight Rider", icon: "bolt.fill",
                      tint: Color(red: 1.0, green: 0.25, blue: 0.2)),
    SoftwareAnimation(id: "police", name: "Police", icon: "light.beacon.max.fill",
                      tint: Color(red: 0.95, green: 0.3, blue: 0.35)),
    SoftwareAnimation(id: "twinkle", name: "Twinkle", icon: "star.fill",
                      tint: Color(red: 1.0, green: 0.9, blue: 0.5)),
    SoftwareAnimation(id: "fire", name: "Fire", icon: "flame.fill",
                      tint: Color(red: 1.0, green: 0.55, blue: 0.15)),
    SoftwareAnimation(id: "plasma", name: "Plasma", icon: "wand.and.stars",
                      tint: Color(red: 0.85, green: 0.45, blue: 1.0)),
    SoftwareAnimation(id: "chase", name: "Theater Chase", icon: "sparkles",
                      tint: Color(red: 0.3, green: 0.9, blue: 0.55)),
]

/// Deterministic pseudo-random 0..<1 used by the flicker-based effects.
func hash01(_ a: Int, _ b: Int) -> Double {
    var x = UInt64(bitPattern: Int64(a &* 374761393 &+ b &* 668265263))
    x = (x ^ (x >> 13)) &* 1274126177
    x ^= x >> 16
    return Double(x % 100003) / 100003.0
}

/// One frame of a software animation. `phase` loops 0..<1 and advances with
/// the Speed slider. Colours and levels are quantized so that consecutive
/// frames only change a few LED points, which keeps live point-painting fast.
func renderSoftwareAnimation(_ id: String, phase: Double, count: Int) -> [SegmentColor] {
    let n = max(1, count)
    let p = phase - floor(phase)
    switch id {
    case "rainbowwave":
        return (0..<n).map { i in
            let h = Double(i) / Double(n) * 360.0 + p * 360.0
            let hq = ((Int((h / 30.0).rounded()) * 30) % 360 + 360) % 360
            return SegmentColor(hue: hq, sat: 100, value: 100)
        }

    case "comet":
        let head = p * Double(n)
        let tailLen = Double(n) * 0.55
        let hues = [0, 215, 210, 205, 200, 195]
        let sats = [100, 100, 100, 100, 95, 80]
        let vals = [0, 12, 30, 50, 70, 90]
        return (0..<n).map { i in
            var d = head - Double(i)
            d -= floor(d / Double(n)) * Double(n)   // 0..<n: distance behind the head
            if d < 0.8 {
                return SegmentColor(hue: 200, sat: 10, value: 100)   // white-hot head
            }
            if d < tailLen {
                let f = 1.0 - d / tailLen
                let k = max(1, min(5, Int(ceil(f * 5.0))))
                return SegmentColor(hue: hues[k], sat: sats[k], value: vals[k])
            }
            return SegmentColor(hue: 215, sat: 100, value: 4)
        }

    case "knight":
        let span = Double(n - 1)
        let q = p * 2.0
        let tri = q - floor(q / 2.0) * 2.0
        let pos = tri <= 1.0 ? tri : 2.0 - tri
        let head = span * pos
        return (0..<n).map { i in
            let d = abs(Double(i) - head)
            if d < 0.55 { return SegmentColor(hue: 0, sat: 25, value: 100) }
            if d < 1.5 { return SegmentColor(hue: 0, sat: 100, value: 85) }
            if d < 2.3 { return SegmentColor(hue: 0, sat: 100, value: 55) }
            if d < 3.1 { return SegmentColor(hue: 0, sat: 100, value: 25) }
            return SegmentColor(hue: 0, sat: 0, value: 0)
        }

    case "police":
        let blue = 240
        let q = Int(p * 48.0)
        let blueSide = q % 4 >= 2
        let bright = q % 2 == 0
        return (0..<n).map { i in
            let left = i < n / 2
            if blueSide {
                if left { return SegmentColor(hue: 0, sat: 0, value: 0) }
                return SegmentColor(hue: blue, sat: 100, value: bright ? 100 : 22)
            }
            if left { return SegmentColor(hue: 0, sat: 100, value: bright ? 100 : 22) }
            return SegmentColor(hue: 0, sat: 0, value: 0)
        }

    case "twinkle":
        let beat = Int(floor(p * 16.0))
        let hues = [0, 205, 45, 190]
        let sats = [0, 18, 55, 60]
        let levels = [55, 78, 100]
        let base = SegmentColor(hue: 215, sat: 100, value: 5)
        return (0..<n).map { i in
            let r = hash01(beat, i)
            if r < 0.26 {
                let pick = Int(hash01(beat &+ 5, i) * 4) % 4
                let lvl = Int(hash01(beat &+ 17, i) * 3) % 3
                return SegmentColor(hue: hues[pick], sat: sats[pick], value: levels[lvl])
            }
            return base
        }

    case "fire":
        return (0..<n).map { i in
            // Each LED re-rolls its ember colour on its own schedule, so only a
            // few points change on any given frame while the fire keeps crackling.
            let offset = hash01(900 &+ i, 31)
            let u = p * 12.0 + offset
            let step = Int(floor(u))
            let r = hash01(step, i &* 7 &+ 3)
            let warmth = hash01(step &+ 13, i &* 5 &+ 1)
            let v = 14 + Int((r * 86.0).rounded())
            let hue = 4 + Int((warmth * 26.0).rounded())
            return SegmentColor(hue: hue, sat: 100, value: v)
        }

    case "plasma":
        return (0..<n).map { i in
            let x = Double(i) / Double(n)
            let a = sin((x * 1.0 + p) * 2.0 * .pi)
            let b = sin((x * 2.0 - p) * 2.0 * .pi + 1.0)
            let raw = 215.0 + 70.0 * a + 35.0 * b
            let hq = ((Int((raw / 30.0).rounded()) * 30) % 360 + 360) % 360
            let wave = 0.5 + 0.5 * sin((x * 1.5 + p * 2.0) * 2.0 * .pi)
            let v = wave < 0.33 ? 52 : (wave < 0.66 ? 74 : 95)
            return SegmentColor(hue: hq, sat: 100, value: v)
        }

    case "chase":
        let palette = [0, 55, 120, 185, 240, 300]
        let step = Int(floor(p * 24.0))
        let hue = palette[(step / 4) % palette.count]
        return (0..<n).map { i in
            if (i + step) % 3 == 0 {
                return SegmentColor(hue: hue, sat: 100, value: 100)
            }
            return SegmentColor(hue: hue, sat: 100, value: 6)
        }

    default:
        return uniformSegments(0, 100)
    }
}

/// Effective colour of one LED after master brightness scaling, normalized so
/// every off LED compares equal.
struct LiveColor: Hashable {
    let hue: Int
    let sat: Int
    let val: Int
}

// MARK: - Protocol builders

func powerPayload(_ on: Bool) -> [UInt8] {
    var p: [UInt8] = [0x3B, on ? 0x23 : 0x24, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    p.append(UInt8(p.reduce(0) { ($0 + Int($1)) } & 0xFF))
    return p
}

func patternPayload(segments: [SegmentColor], brightness: Int) -> [UInt8] {
    let n = segments.count
    let bri = max(1, min(100, brightness))
    var out: [UInt8] = [0xE1, 0x03, 0x00, UInt8(n & 0xFF), 0x00, 0x00, UInt8(n & 0xFF)]
    out.reserveCapacity(7 + n * 4)
    for s in segments {
        let h = ((s.hue % 360) + 360) % 360
        let sat = max(0, min(100, s.sat))
        let packed = (h << 7) | sat
        // Scale the master brightness by the per-segment value (0 = segment off).
        let v = max(0, min(100, s.value))
        let scaled = v == 0 ? 0 : max(1, min(100, (bri * v + 50) / 100))
        out.append(contentsOf: [0xA1, UInt8((packed >> 8) & 0xFF), UInt8(packed & 0xFF), UInt8(scaled)])
    }
    return out
}

/// Clears the strip and enters pixel-drawing ("Scribble") mode (`E1 04`).
func pixelBasePayload(count: Int) -> [UInt8] {
    let n = max(1, min(255, count))
    var out: [UInt8] = [0xE1, 0x04, 0x00, 0x00, 0x01, 0x50, 0x32, 0x00, UInt8(n)]
    out.reserveCapacity(9 + n * 5)
    for _ in 0..<n {
        out.append(contentsOf: [0x00, 0x00, 0x00, 0x00, 0x64])
    }
    return out
}

/// Paints the LEDs selected by `mask` one colour (`E1 0D`, the app's live brush).
func paintPointsPayload(hue: Int, sat: Int, val: Int, mask: [UInt8]) -> [UInt8] {
    let h = ((hue % 360) + 360) % 360
    let s = max(0, min(100, sat))
    let v = max(0, min(100, val))
    let packed = (h << 7) | s
    return [0xE1, 0x0D, 0x00, 0x01, 0x50, 0x32, 0x00,
            UInt8((packed >> 8) & 0xFF), UInt8(packed & 0xFF), UInt8(v), 0x64] + mask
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
    @Published var activeSoftwareAnimation: String? = nil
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
    private var hasSavedBrightness = false
    private var suppressUntil = Date.distantPast
    private var lastEffectTX = Date.distantPast

    private var scanTimeout: Timer?
    private var syncTimer: Timer?
    private var verifyWork: DispatchWorkItem?
    private var retryWork: DispatchWorkItem?
    private var trailingEffectWork: DispatchWorkItem?

    // Software-rendered animation streaming state. Frames are painted onto the
    // lamp one point (or colour group) at a time with E1 0D live-brush commands.
    private var softwareTimer: Timer?
    private var softwarePhase = 0.0
    private var softwareTickCount = 0
    private var softwareFramesSent = 0
    private var softwareCommandsSent = 0
    private var liveSessionActive = false
    private var liveBaseWork: DispatchWorkItem?
    private var paintedLEDs: [LiveColor?] = Array(repeating: nil, count: segmentCount)

    private var currentSpeed: Int {
        max(1, min(100, Int(animationSpeed.rounded())))
    }

    private var activeAnimationPreset: AnimationPreset? {
        guard let id = activeAnimation else { return nil }
        return animations.first { $0.id == id }
    }

    private var activeSoftwarePreset: SoftwareAnimation? {
        guard let id = activeSoftwareAnimation else { return nil }
        return softwareAnimations.first { $0.id == id }
    }

    /// Live point-painting refreshes at 20 fps regardless of the Speed setting.
    private var softwareTickInterval: TimeInterval { 0.05 }

    /// Phase advance per frame: 0.12 cycles/s at speed 1 up to 0.52 at speed 100.
    private var softwarePhaseStep: Double {
        0.006 + 0.020 * (Double(currentSpeed) / 100.0)
    }

    override init() {
        if let savedBri = UserDefaults.standard.object(forKey: "LightsControl.brightness") as? Double {
            let clamped = max(1, min(100, savedBri))
            brightness = clamped
            currentBrightness = Int(clamped.rounded())
            hasSavedBrightness = true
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
        syncTimer = nil
        trailingEffectWork?.cancel()
        stopSoftwareAnimation()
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
        stopSoftwareAnimation()
        syncTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            guard let self = self, self.status == .connected else { return }
            if Date() >= self.suppressUntil && !self.dragging && self.softwareTimer == nil {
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
            stopSoftwareAnimation()
            activeScenario = nil
            activeSwatch = nil
            activeAnimation = nil
            if mode == 0x24 {
                // Static color mode: adopt the lamp's brightness only on the very first
                // run, otherwise the user's saved slider level is the source of truth.
                if !hasSavedBrightness {
                    brightness = Double(clampedBri)
                    currentBrightness = clampedBri
                    UserDefaults.standard.set(brightness, forKey: "LightsControl.brightness")
                    hasSavedBrightness = true
                }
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
        // The lamp's reported brightness is unreliable while patterns/animations run
        // (it reports the palette value or a stale level), so the slider is the local
        // source of truth and is re-sent with every command instead of being synced.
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
            stopSoftwareTimer()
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
        hasSavedBrightness = true
        UserDefaults.standard.set(value, forKey: "LightsControl.brightness")
        guard isOn, status == .connected else { return }
        // Live animations stream continuously; the next frame picks up the new level.
        if activeSoftwareAnimation != nil { return }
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
        guard isOn, status == .connected else { return }
        if activeSoftwareAnimation != nil {
            // The 20 fps paint loop picks up the new phase step on its next frame.
            return
        }
        guard activeAnimation != nil else { return }
        throttledEffectSend()
    }

    func setColorFromPicker(_ color: Color) {
        clearSoftwareAnimation()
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
        clearSoftwareAnimation()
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
        clearSoftwareAnimation()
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
        clearSoftwareAnimation()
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

    // MARK: Software-rendered animations

    func applySoftwareAnimation(_ anim: SoftwareAnimation) {
        guard status == .connected else { return }
        cancelLiveStart()
        stopSoftwareTimer()
        activeSoftwareAnimation = anim.id
        activeAnimation = nil
        activeScenario = nil
        activeSwatch = nil
        softwarePhase = 0
        softwareTickCount = 0
        softwareFramesSent = 0
        softwareCommandsSent = 0
        liveSessionActive = false
        paintedLEDs = Array(repeating: nil, count: segmentCount)
        let animID = anim.id
        if !isOn {
            isOn = true
            sendCommand(powerPayload(true), label: "power-on")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
                guard let self = self, self.isOn, self.status == .connected,
                      self.activeSoftwareAnimation == animID else { return }
                self.beginSoftwareSession(animID: animID)
            }
        } else {
            beginSoftwareSession(animID: animID)
        }
    }

    /// Sends the pixel-mode base frame once, then starts the 20 fps paint loop.
    private func beginSoftwareSession(animID: String) {
        guard status == .connected, isOn, activeSoftwareAnimation == animID,
              let p = peripheral, let c = writeChar else { return }
        cancelLiveStart()
        stopSoftwareTimer()
        let base = pixelBasePayload(count: segmentCount)
        suppressUntil = Date().addingTimeInterval(0.8)
        p.writeValue(makeFrame(base), for: c, type: .withoutResponse)
        logLine("TX live-base(\(animID)) len=\(base.count)")
        paintedLEDs = Array(repeating: LiveColor(hue: 0, sat: 0, val: 0), count: segmentCount)
        liveSessionActive = true
        let w = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.liveBaseWork = nil
            guard self.status == .connected, self.isOn,
                  self.activeSoftwareAnimation == animID, self.liveSessionActive else { return }
            self.startSoftwareTimer()
            self.softwareTick()
        }
        liveBaseWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: w)
    }

    private func cancelLiveStart() {
        liveBaseWork?.cancel()
        liveBaseWork = nil
    }

    private func startSoftwareTimer() {
        stopSoftwareTimer()
        let t = Timer(timeInterval: softwareTickInterval, repeats: true) { [weak self] _ in
            self?.softwareTick()
        }
        t.tolerance = 0.003
        RunLoop.main.add(t, forMode: .common)
        softwareTimer = t
    }

    private func stopSoftwareTimer() {
        softwareTimer?.invalidate()
        softwareTimer = nil
    }

    /// Clears the live animation selection and stops streaming.
    private func stopSoftwareAnimation() {
        cancelLiveStart()
        stopSoftwareTimer()
        activeSoftwareAnimation = nil
        liveSessionActive = false
        softwareFramesSent = 0
        softwareCommandsSent = 0
        softwareTickCount = 0
        softwarePhase = 0
        paintedLEDs = Array(repeating: nil, count: segmentCount)
    }

    /// Stop the live stream but keep the selection so power-on can resume it.
    private func clearSoftwareAnimation() {
        stopSoftwareAnimation()
    }

    private func softwareTick() {
        guard status == .connected, isOn, activeSoftwareAnimation != nil else { return }
        softwarePhase += softwarePhaseStep
        if softwarePhase >= 1.0 { softwarePhase -= floor(softwarePhase) }
        softwareTickCount += 1
        sendSoftwareFrame()
    }

    /// Effective colour of one LED after master brightness scaling.
    private func effectiveLiveColor(_ seg: SegmentColor, brightness: Int) -> LiveColor {
        let v = max(0, min(100, seg.value))
        let scaled = v == 0 ? 0 : max(1, min(100, (brightness * v + 50) / 100))
        if scaled == 0 { return LiveColor(hue: 0, sat: 0, val: 0) }
        let h = ((seg.hue % 360) + 360) % 360
        let s = max(0, min(100, seg.sat))
        return LiveColor(hue: h, sat: s, val: scaled)
    }

    private func sendSoftwareFrame() {
        guard status == .connected, isOn, let sw = activeSoftwarePreset,
              liveSessionActive, let p = peripheral, let c = writeChar else { return }
        let frameSegs = renderSoftwareAnimation(sw.id, phase: softwarePhase, count: segmentCount)
        let bri = max(1, min(100, currentBrightness))
        let n = segmentCount
        let maskBytes = (n + 7) / 8
        var order: [LiveColor] = []
        var masks: [LiveColor: [UInt8]] = [:]
        for i in 0..<n {
            let target = effectiveLiveColor(frameSegs[i], brightness: bri)
            if paintedLEDs[i] == target { continue }
            if masks[target] == nil {
                order.append(target)
                masks[target] = [UInt8](repeating: 0, count: maskBytes)
            }
            masks[target]![i / 8] |= UInt8(1 << (7 - (i % 8)))
        }

        let budget = 12
        var sent = 0
        // CoreBluetooth marks the queue full after a single write, so check only
        // once per frame; a small batch of point-paint commands fits comfortably.
        if !order.isEmpty && p.canSendWriteWithoutResponse {
            for col in order {
                if sent >= budget { break }
                let mask = masks[col]!
                let payload = paintPointsPayload(hue: col.hue, sat: col.sat, val: col.val, mask: mask)
                suppressUntil = Date().addingTimeInterval(0.6)
                p.writeValue(makeFrame(payload), for: c, type: .withoutResponse)
                sent += 1
                softwareCommandsSent += 1
                for i in 0..<n where mask[i / 8] & UInt8(1 << (7 - (i % 8))) != 0 {
                    paintedLEDs[i] = col
                }
            }
        }
        softwareFramesSent += 1
        if softwareFramesSent == 1 || softwareFramesSent % 40 == 0 {
            logLine("TX live(\(sw.name) frame=\(softwareTickCount) bri=\(currentBrightness) spd=\(currentSpeed) cmds=\(sent)/\(order.count) total=\(softwareCommandsSent))")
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
        if let sw = activeSoftwarePreset {
            if !liveSessionActive {
                beginSoftwareSession(animID: sw.id)
                return
            }
            if softwareTimer == nil {
                // Power-on resume: repaint every LED in case the lamp cleared its buffer.
                paintedLEDs = Array(repeating: nil, count: segmentCount)
                startSoftwareTimer()
                softwareTick()
            }
            return
        }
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
                .font(.system(size: 11.5, weight: .semibold))
                .padding(.horizontal, 9)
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

    private var liveTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: gridColumns, spacing: 8) {
                ForEach(softwareAnimations) { anim in
                    effectButton(name: anim.name, icon: anim.icon, tint: anim.tint,
                                 selected: vm.isOn && vm.activeSoftwareAnimation == anim.id) {
                        vm.applySoftwareAnimation(anim)
                    }
                }
            }
            speedControl
            Text("Drawn live on this Mac and painted point by point at 20 fps. Brightness and Speed apply instantly.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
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
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    tabButton("Scenarios", 0)
                    tabButton("Native", 1)
                    tabButton("Live FX", 2)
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
                } else if effectTab == 1 {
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
                } else {
                    liveTab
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
