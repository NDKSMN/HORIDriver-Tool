import Foundation

// MARK: - Logical controls (must match HORIProtocol.h order)

enum Control: Int, CaseIterable, Identifiable {
    case a = 0, b, x, y, lb, rb, start, back, ls, rs, dup, ddown, dleft, dright, guide, brake, gas

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .a: return "A"
        case .b: return "B"
        case .x: return "X"
        case .y: return "Y"
        case .lb: return "LB (left bumper)"
        case .rb: return "RB (right bumper)"
        case .start: return "Menu (Start)"
        case .back: return "View (Back)"
        case .ls: return "Left stick click"
        case .rs: return "Right stick click"
        case .dup: return "D-pad Up"
        case .ddown: return "D-pad Down"
        case .dleft: return "D-pad Left"
        case .dright: return "D-pad Right"
        case .guide: return "Guide (Xbox button)"
        case .brake: return "Brake pedal (LT)"
        case .gas: return "Gas pedal (RT)"
        }
    }

    var shortTitle: String {
        switch self {
        case .a: return "A"
        case .b: return "B"
        case .x: return "X"
        case .y: return "Y"
        case .lb: return "LB"
        case .rb: return "RB"
        case .start: return "MENU"
        case .back: return "VIEW"
        case .ls: return "LS"
        case .rs: return "RS"
        case .dup: return "UP"
        case .ddown: return "DOWN"
        case .dleft: return "LEFT"
        case .dright: return "RIGHT"
        case .guide: return "GUIDE"
        case .brake: return "BRAKE"
        case .gas: return "GAS"
        }
    }

    var isPedal: Bool { self == .brake || self == .gas }

    /// Raw GIP button bit (see kext gipToControl()).
    var gipBit: UInt16 {
        switch self {
        case .start: return 0x0004
        case .back: return 0x0008
        case .a: return 0x0010
        case .b: return 0x0020
        case .x: return 0x0040
        case .y: return 0x0080
        case .dup: return 0x0100
        case .ddown: return 0x0200
        case .dleft: return 0x0400
        case .dright: return 0x0800
        case .lb: return 0x1000
        case .rb: return 0x2000
        case .ls: return 0x4000
        case .rs: return 0x8000
        default: return 0
        }
    }

    /// Xbox 360 HID button bit (see Xbox360HIDDescriptor.h).  Zero for pedals.
    var xboxBit: UInt16 {
        switch self {
        case .a: return 0x1000
        case .b: return 0x2000
        case .x: return 0x4000
        case .y: return 0x8000
        case .lb: return 0x0100
        case .rb: return 0x0200
        case .start: return 0x0010
        case .back: return 0x0020
        case .ls: return 0x0040
        case .rs: return 0x0080
        case .dup: return 0x0001
        case .ddown: return 0x0002
        case .dleft: return 0x0004
        case .dright: return 0x0008
        case .guide: return 0x0400
        case .brake, .gas: return 0
        }
    }
}

let HORI_CONTROL_NONE = 255

// MARK: - Byte helpers

extension Data {
    func u16(_ o: Int) -> UInt16 {
        UInt16(self[o]) | (UInt16(self[o + 1]) << 8)
    }
    func i16(_ o: Int) -> Int16 { Int16(bitPattern: u16(o)) }
    func u32(_ o: Int) -> UInt32 {
        UInt32(self[o]) | (UInt32(self[o + 1]) << 8) | (UInt32(self[o + 2]) << 16) | (UInt32(self[o + 3]) << 24)
    }
    func i32(_ o: Int) -> Int32 { Int32(bitPattern: u32(o)) }

    mutating func setU8(_ o: Int, _ v: UInt8) { self[o] = v }
    mutating func setU16(_ o: Int, _ v: UInt16) {
        self[o] = UInt8(v & 0xFF)
        self[o + 1] = UInt8((v >> 8) & 0xFF)
    }
    mutating func setI16(_ o: Int, _ v: Int16) { setU16(o, UInt16(bitPattern: v)) }
    mutating func setU32(_ o: Int, _ v: UInt32) {
        self[o] = UInt8(v & 0xFF)
        self[o + 1] = UInt8((v >> 8) & 0xFF)
        self[o + 2] = UInt8((v >> 16) & 0xFF)
        self[o + 3] = UInt8((v >> 24) & 0xFF)
    }

    func cString(_ offset: Int, _ length: Int) -> String {
        let slice = self[offset..<(offset + length)]
        let end = slice.firstIndex(of: 0) ?? slice.endIndex
        return String(decoding: slice[slice.startIndex..<end], as: UTF8.self)
    }
}

// MARK: - Configuration

struct HORIConfig: Equatable, Codable {
    var remap: [UInt8]
    var steerCenter: Int16
    var steerLeft: Int16
    var steerRight: Int16
    var deadzonePct10: UInt16
    var rangeDeg: UInt16
    var sensitivity: UInt16
    var generation: UInt32

    static let configSize = 44
    static let configVersion: UInt32 = 1

    static let `default` = HORIConfig(
        remap: (0..<17).map { UInt8($0) },
        steerCenter: 0,
        steerLeft: -32768,
        steerRight: 32767,
        deadzonePct10: 0,
        rangeDeg: 900,
        sensitivity: 100,
        generation: 0
    )

    init(remap: [UInt8], steerCenter: Int16, steerLeft: Int16, steerRight: Int16,
         deadzonePct10: UInt16, rangeDeg: UInt16, sensitivity: UInt16, generation: UInt32) {
        self.remap = remap
        self.steerCenter = steerCenter
        self.steerLeft = steerLeft
        self.steerRight = steerRight
        self.deadzonePct10 = deadzonePct10
        self.rangeDeg = rangeDeg
        self.sensitivity = sensitivity
        self.generation = generation
    }

    /// Decode JSON saved by an older or newer app.  Missing fields use defaults.
    /// Values are clamped to the ranges the driver accepts.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = HORIConfig.default
        let decoded = try c.decodeIfPresent([UInt8].self, forKey: .remap) ?? d.remap
        let base = HORIConfig(
            remap: decoded.count == 17 ? decoded : d.remap,
            steerCenter: try c.decodeIfPresent(Int16.self, forKey: .steerCenter) ?? d.steerCenter,
            steerLeft: try c.decodeIfPresent(Int16.self, forKey: .steerLeft) ?? d.steerLeft,
            steerRight: try c.decodeIfPresent(Int16.self, forKey: .steerRight) ?? d.steerRight,
            deadzonePct10: try c.decodeIfPresent(UInt16.self, forKey: .deadzonePct10) ?? d.deadzonePct10,
            rangeDeg: try c.decodeIfPresent(UInt16.self, forKey: .rangeDeg) ?? d.rangeDeg,
            sensitivity: try c.decodeIfPresent(UInt16.self, forKey: .sensitivity) ?? d.sensitivity,
            generation: try c.decodeIfPresent(UInt32.self, forKey: .generation) ?? 0
        )
        self = base.sanitized()
    }

    /// Clamp every field to what the driver accepts (see sanitizeConfig in
    /// HORIGIPWheel.cpp).  Invalid remap entries fall back to identity.
    func sanitized() -> HORIConfig {
        var c = self
        var r = [UInt8](repeating: 0, count: 17)
        for i in 0..<17 {
            let v: UInt8 = i < c.remap.count ? c.remap[i] : UInt8(i)
            r[i] = (v < 17 || v == 255) ? v : UInt8(i)
        }
        c.remap = r

        let center = min(30000, max(-30000, Int(c.steerCenter)))
        c.steerCenter = Int16(center)
        var left = Int(c.steerLeft)
        var right = Int(c.steerRight)
        if left > center - 1000 { left = center - 1000 }
        if left < -32768 { left = -32768 }
        if right < center + 1000 { right = center + 1000 }
        if right > 32767 { right = 32767 }
        c.steerLeft = Int16(left)
        c.steerRight = Int16(right)
        c.deadzonePct10 = min(500, c.deadzonePct10)
        c.rangeDeg = min(1080, max(90, c.rangeDeg))
        c.sensitivity = min(200, max(50, c.sensitivity))
        return c
    }

    func sameSettings(as other: HORIConfig) -> Bool {
        remap == other.remap &&
        steerCenter == other.steerCenter &&
        steerLeft == other.steerLeft &&
        steerRight == other.steerRight &&
        deadzonePct10 == other.deadzonePct10 &&
        rangeDeg == other.rangeDeg &&
        sensitivity == other.sensitivity
    }

    var isDefault: Bool { sameSettings(as: .default) }

    /// Controls that are not mapped to themselves ("Nothing" counts as changed).
    var changedRemapCount: Int {
        (0..<17).filter { i in
            let dst = i < remap.count ? remap[i] : UInt8(i)
            return dst != UInt8(i)
        }.count
    }

    var deadzonePercent: Double { Double(deadzonePct10) / 10.0 }
    var halfRangeDegrees: Int { Int(rangeDeg) / 2 }

    func destination(for source: Control) -> Int {
        guard source.rawValue < remap.count else { return source.rawValue }
        return Int(remap[source.rawValue])
    }

    func destinationName(for source: Control) -> String {
        let d = destination(for: source)
        if d == Int(HORI_CONTROL_NONE) { return "Nothing (disabled)" }
        return Control(rawValue: d)?.title ?? "Nothing (disabled)"
    }

    func encode() -> Data {
        var d = Data(count: HORIConfig.configSize)
        d.setU32(0, UInt32(HORIConfig.configSize))
        d.setU32(4, HORIConfig.configVersion)
        for i in 0..<17 {
            d.setU8(8 + i, i < remap.count ? remap[i] : UInt8(i))
        }
        d.setI16(28, steerCenter)
        d.setI16(30, steerLeft)
        d.setI16(32, steerRight)
        d.setU16(34, deadzonePct10)
        d.setU16(36, rangeDeg)
        d.setU16(38, sensitivity)
        d.setU32(40, generation)
        return d
    }

    static func decode(_ data: Data) -> HORIConfig? {
        guard data.count >= HORIConfig.configSize,
              data.u32(0) == UInt32(HORIConfig.configSize),
              data.u32(4) == HORIConfig.configVersion else { return nil }
        var r = [UInt8](repeating: 0, count: 17)
        for i in 0..<17 { r[i] = data[8 + i] }
        return HORIConfig(
            remap: r,
            steerCenter: data.i16(28),
            steerLeft: data.i16(30),
            steerRight: data.i16(32),
            deadzonePct10: data.u16(34),
            rangeDeg: data.u16(36),
            sensitivity: data.u16(38),
            generation: data.u32(40)
        ).sanitized()
    }

    var summary: String {
        let dz = String(format: "%.1f%%", deadzonePercent)
        return "range=\(rangeDeg)deg sens=\(sensitivity)% deadzone=\(dz) center=\(steerCenter) left=\(steerLeft) right=\(steerRight) remaps=\(changedRemapCount)"
    }
}

// MARK: - Driver info

struct HORIInfo: Equatable {
    var flags: UInt32
    var vendorId: UInt32
    var productId: UInt32
    var model: String
    var version: String
    var configGeneration: UInt32
    var inputPackets: UInt32
    var logLength: UInt32

    var isActive: Bool { flags & 1 != 0 }
    var usbID: String { String(format: "%04X:%04X", vendorId, productId) }

    /// Must match HORI_ABI_VERSION in driver/HORIGIPWheel/HORIProtocol.h.
    static let abiVersion: UInt32 = 3

    static func decode(_ data: Data) -> HORIInfo? {
        guard data.count >= 124,
              data.u32(0) == 0x48445249,
              data.u32(4) == HORIInfo.abiVersion,
              data.u32(8) == 124 else { return nil }
        return HORIInfo(
            flags: data.u32(12),
            vendorId: data.u32(16),
            productId: data.u32(20),
            model: data.cString(24, 64),
            version: data.cString(88, 24),
            configGeneration: data.u32(112),
            inputPackets: data.u32(116),
            logLength: data.u32(120)
        )
    }
}

// MARK: - Live state

struct HORIState: Equatable {
    var active: Bool
    var inputAgeMs: UInt32
    var inputPackets: UInt32
    var gipButtons: UInt16
    var rawSteer: Int16
    var rawLY: Int16
    var rawRX: Int16
    var rawRY: Int16
    var rawBrake: UInt16
    var rawGas: UInt16
    var guidePressed: Bool
    var hidButtons: UInt16
    var hidLT: UInt8
    var hidRT: UInt8
    var outLX: Int16
    var outLY: Int16
    var outRX: Int16
    var outRY: Int16
    var configGeneration: UInt32
    var remapActive: Bool

    static let zero = HORIState(
        active: false, inputAgeMs: 0xFFFFFFFF, inputPackets: 0, gipButtons: 0,
        rawSteer: 0, rawLY: 0, rawRX: 0, rawRY: 0, rawBrake: 0, rawGas: 0,
        guidePressed: false, hidButtons: 0, hidLT: 0, hidRT: 0,
        outLX: 0, outLY: 0, outRX: 0, outRY: 0, configGeneration: 0, remapActive: false
    )

    var hasRecentInput: Bool { inputAgeMs != 0xFFFFFFFF && inputAgeMs < 3000 }
    var hasEverHadInput: Bool { inputAgeMs != 0xFFFFFFFF }

    static func decode(_ data: Data) -> HORIState? {
        guard data.count >= 104,
              data.u32(0) == 0x48445354,
              data.u32(4) == 104 else { return nil }
        return HORIState(
            active: data.u32(8) != 0,
            inputAgeMs: data.u32(12),
            inputPackets: data.u32(16),
            gipButtons: UInt16(truncatingIfNeeded: data.u32(20)),
            rawSteer: Int16(truncatingIfNeeded: data.i32(24)),
            rawLY: Int16(truncatingIfNeeded: data.i32(28)),
            rawRX: Int16(truncatingIfNeeded: data.i32(32)),
            rawRY: Int16(truncatingIfNeeded: data.i32(36)),
            rawBrake: UInt16(truncatingIfNeeded: data.u32(40)),
            rawGas: UInt16(truncatingIfNeeded: data.u32(44)),
            guidePressed: data.u32(48) != 0,
            hidButtons: UInt16(truncatingIfNeeded: data.u32(52)),
            hidLT: UInt8(truncatingIfNeeded: data.u32(56)),
            hidRT: UInt8(truncatingIfNeeded: data.u32(60)),
            outLX: Int16(truncatingIfNeeded: data.i32(64)),
            outLY: Int16(truncatingIfNeeded: data.i32(68)),
            outRX: Int16(truncatingIfNeeded: data.i32(72)),
            outRY: Int16(truncatingIfNeeded: data.i32(76)),
            configGeneration: data.u32(80),
            remapActive: data.u32(84) != 0
        )
    }

    /// Raw physical state of a control (before remapping).
    func rawPressed(_ c: Control) -> Bool {
        ControlRules.rawPressed(c, guide: guidePressed, gipButtons: gipButtons, rawBrake: rawBrake, rawGas: rawGas)
    }

    func rawLevel(_ c: Control) -> Double {
        ControlRules.rawLevel(c, guide: guidePressed, gipButtons: gipButtons, rawBrake: rawBrake, rawGas: rawGas)
    }

    /// Final state sent to macOS (after remapping).
    func outputPressed(_ c: Control) -> Bool {
        ControlRules.outputPressed(c, hidButtons: hidButtons, hidLT: hidLT, hidRT: hidRT)
    }

    func outputLevel(_ c: Control) -> Double {
        ControlRules.outputLevel(c, hidButtons: hidButtons, hidLT: hidLT, hidRT: hidRT)
    }
}

/// Shared control thresholds for `HORIState` and the SwiftUI `LiveStore`.
/// The inputs are autoclosures so each caller only reads the fields its
/// control needs; this keeps per-field Observation tracking narrow.
enum ControlRules {
    static func rawPressed(_ c: Control,
                           guide: @autoclosure () -> Bool,
                           gipButtons: @autoclosure () -> UInt16,
                           rawBrake: @autoclosure () -> UInt16,
                           rawGas: @autoclosure () -> UInt16) -> Bool {
        switch c {
        case .guide: return guide()
        case .brake: return rawBrake() >= 512
        case .gas: return rawGas() >= 512
        default: return c.gipBit != 0 && (gipButtons() & c.gipBit) != 0
        }
    }

    static func rawLevel(_ c: Control,
                         guide: @autoclosure () -> Bool,
                         gipButtons: @autoclosure () -> UInt16,
                         rawBrake: @autoclosure () -> UInt16,
                         rawGas: @autoclosure () -> UInt16) -> Double {
        switch c {
        case .brake: return min(1, max(0, Double(rawBrake()) / 1023.0))
        case .gas: return min(1, max(0, Double(rawGas()) / 1023.0))
        default: return rawPressed(c, guide: guide(), gipButtons: gipButtons(),
                                  rawBrake: rawBrake(), rawGas: rawGas()) ? 1 : 0
        }
    }

    static func outputPressed(_ c: Control,
                              hidButtons: @autoclosure () -> UInt16,
                              hidLT: @autoclosure () -> UInt8,
                              hidRT: @autoclosure () -> UInt8) -> Bool {
        switch c {
        case .brake: return hidLT() >= 8
        case .gas: return hidRT() >= 8
        default: return c.xboxBit != 0 && (hidButtons() & c.xboxBit) != 0
        }
    }

    static func outputLevel(_ c: Control,
                            hidButtons: @autoclosure () -> UInt16,
                            hidLT: @autoclosure () -> UInt8,
                            hidRT: @autoclosure () -> UInt8) -> Double {
        switch c {
        case .brake: return min(1, max(0, Double(hidLT()) / 255.0))
        case .gas: return min(1, max(0, Double(hidRT()) / 255.0))
        default: return outputPressed(c, hidButtons: hidButtons(), hidLT: hidLT(), hidRT: hidRT()) ? 1 : 0
        }
    }
}
