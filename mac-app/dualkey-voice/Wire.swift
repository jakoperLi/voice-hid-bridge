import Foundation

struct WireStatus: Equatable {
    let bytes: [UInt8]
    init?(_ data: Data) {
        guard data.count == 20, data.first == 1 else { return nil }
        bytes = Array(data)
    }
    private init(bytes: [UInt8]) { self.bytes = bytes }
    func withoutAuthorization() -> WireStatus {
        var copy = bytes
        copy[3] &= ~UInt8(1)
        return WireStatus(bytes: copy)
    }
    var mode: UInt8 { bytes[1] }
    var isESPKeyboard: Bool { mode == 5 }
    var s3SwitchCount: UInt8? {
        isESPKeyboard && authorized && bytes[4] & 0x80 != 0 ? bytes[4] & 0x7f : nil
    }
    var position: BoardPosition? {
        switch mode {
        case 1, 2: .center
        case 3: .left
        case 4: .right
        default: nil
        }
    }
    var stage: UInt8 { bytes[2] }
    var authorized: Bool { bytes[3] & 1 != 0 }
    var pairing: Bool { bytes[3] & 2 != 0 }
    var draft: Bool { bytes[3] & 4 != 0 }
    var usb: Bool { bytes[3] & 8 != 0 }
    var supportsMacHex: Bool { isESPKeyboard && bytes[3] & 32 != 0 }
    var configuredEnter: Bool { !isESPKeyboard && bytes[3] & 32 != 0 }
    var key1Action: DeviceKey1? { DeviceKey1(rawValue: bytes[3] >> 6) }
    var preferredMode: UInt8 { bytes[4] }
    var result: UInt8 { bytes[5] }
    var job: UInt32 { Wire.read(bytes, 6, 4) }
    var lastJob: UInt32 { Wire.read(bytes, 10, 4) }
    var progress: UInt32 { stage == 4 || stage == 5 ? Wire.read(bytes, 14, 2) : 0 }
    var total: UInt32 { stage == 4 || stage == 5 ? Wire.read(bytes, 16, 2) : 0 }
    var palettePage: Data { Data(bytes[14..<18]) }
    var ack: UInt8 { bytes[18] }
    var ackResult: UInt8 { bytes[19] }

    // ACK bytes and idle palette pages only matter to the BLE protocol, not to the views.
    func hasSamePresentation(as other: WireStatus) -> Bool {
        bytes.prefix(14).elementsEqual(other.bytes.prefix(14)) &&
            progress == other.progress && total == other.total
    }
}

enum DeviceVoiceMode: UInt8, CaseIterable {
    case hold = 1, toggle
    var label: String { self == .hold ? "按住说" : "点按录音" }
    var gestureHint: String {
        switch self {
        case .hold: "按住约 0.3 秒开始，松手停录。允许回车后，轻点可提交。"
        case .toggle: "点按开始或停录。允许回车后，按住约 0.65 秒再松手可提交。"
        }
    }
}

enum TypingPace: UInt8, CaseIterable {
    case automatic = 255, stable = 0, balanced = 1, legacyFast = 2

    static func restored(_ prefs: UserDefaults) -> Self {
        if let value = prefs.object(forKey: "typingPace") as? Int,
           let raw = UInt8(exactly: value), let pace = Self(rawValue: raw) { return pace }
        // Old versions saved 20 ms even without a user choice. Migrate that
        // indistinguishable default, but keep the other explicitly chosen speeds.
        switch prefs.integer(forKey: "speed") {
        case 1: return .balanced
        case 2: return .legacyFast
        default: return .automatic
        }
    }

    func wireValue(supportsFastUnicode: Bool) -> UInt8 {
        self == .automatic ? (supportsFastUnicode ? Wire.fastUnicodeSpeed : Self.legacyFast.rawValue) : rawValue
    }

    var label: String {
        switch self {
        case .automatic: "自动 · 优先快档"
        case .stable: "20 ms · 兼容"
        case .balanced: "10 ms · 均衡"
        case .legacyFast: "5 ms · 保留中文等待"
        }
    }
}

enum DeviceKey1: UInt8, CaseIterable {
    case repeatBackspace = 1, singleBackspace, noBackspace
    var label: String {
        switch self {
        case .repeatBackspace: "短按退格，长按连删"
        case .singleBackspace: "每次按下只删一格"
        case .noBackspace: "关闭退格"
        }
    }
}

enum BoardPosition: Int, CaseIterable {
    case left, center, right
    var label: String {
        switch self { case .left: "左档"; case .center: "中档"; case .right: "右档" }
    }
}

enum BoardKey: Int, CaseIterable {
    case key2, key1
    var label: String { self == .key2 ? "Key2" : "Key1" }
}

enum BindingAction: UInt8, CaseIterable {
    case factory, unassigned, voice, repeatErase, singleErase, cancel, switchMode, pair, switchAndPair, shortcut
    var label: String {
        switch self {
        case .factory: "默认动作"
        case .unassigned: "未分配"
        case .voice: "录音"
        case .repeatErase: "退格 · 长按连删"
        case .singleErase: "退格 · 每次一格"
        case .cancel: "中止输入"
        case .switchMode: "切换录音方式"
        case .pair: "蓝牙配对"
        case .switchAndPair: "切模式／蓝牙配对"
        case .shortcut: "自定义快捷键"
        }
    }
    var guidance: String {
        switch self {
        case .factory, .unassigned: ""
        case .voice: ""
        case .repeatErase: "短按退格，长按连删；打字途中按下会中止。"
        case .singleErase: "按一次退一格；打字途中按下会中止。"
        case .cancel: "停止录音或正在处理的输入。"
        case .switchMode: "0.65 秒内松手，切换「按住说」和「点按录音」。"
        case .pair: "按住至少两秒再松手，开启蓝牙配对。"
        case .switchAndPair: "0.65 秒内松手切模式；按住至少 2 秒再松手配对。"
        case .shortcut: "设备空闲时按一次，向 USB 目标发送一次组合键。"
        }
    }
    var symbol: String {
        switch self {
        case .factory, .unassigned: "minus"
        case .voice: "waveform"
        case .repeatErase, .singleErase: "delete.left"
        case .cancel: "stop"
        case .switchMode, .switchAndPair: "arrow.trianglehead.clockwise.rotate.90"
        case .pair: "link"
        case .shortcut: "keyboard"
        }
    }
    func defaultColor(palette: LightPalette, state: WireStatus?) -> LightColor? {
        switch self {
        case .factory, .unassigned: nil
        case .voice, .switchMode, .switchAndPair: palette[state?.preferredMode == 2 ? .toggle : .hold]
        case .repeatErase, .singleErase, .shortcut: palette[.connected]
        case .cancel: palette[.error]
        case .pair: palette[.pairing]
        }
    }
}

struct KeyShortcut: Equatable {
    enum Modifier: UInt8, CaseIterable {
        case control = 1, shift = 2, alt = 4, superKey = 8
        var label: String {
            switch self {
            case .control: "Ctrl"
            case .shift: "Shift"
            case .alt: "Alt"
            case .superKey: "Win/⌘"
            }
        }
    }

    // The gaps at HID usages 0x32 (non-US) and 0x39 (Caps Lock) are not assignable.
    private static let labels = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890").map { String($0) } + [
        "Enter", "Esc", "Backspace", "Tab", "Space", "-", "=", "[", "]", "\\", "", ";", "'", "`", ",", ".", "/", ""
    ] + (1...12).map { "F\($0)" } + [
        "Print Screen", "Scroll Lock", "Pause", "Insert", "Home", "Page Up", "Delete", "End", "Page Down", "→", "←", "↓", "↑"
    ]
    static let keys = labels.enumerated().compactMap { index, label in
        label.isEmpty ? nil : (usage: UInt8(index + 0x04), label: label)
    }
    var modifiers: UInt8 = 0
    var usage: UInt8 = 0
    var isValid: Bool { modifiers & 0xf0 == 0 && Self.keys.contains { $0.usage == usage } }
    var label: String {
        guard let key = Self.keys.first(where: { $0.usage == usage }) else { return "" }
        let modifiers = Modifier.allCases.filter { self.modifiers & $0.rawValue != 0 }.map(\.label)
        return (modifiers + [key.label]).joined(separator: "+")
    }
}

struct DeviceBindings: Equatable {
    struct Entry: Equatable {
        var action: BindingAction = .factory
        var color: LightColor?
        var shortcut = KeyShortcut()
    }
    static let legacySize = 18
    static let shortcutSize = 12
    static let extendedSize = legacySize + shortcutSize
    static let defaults = DeviceBindings()
    private var entries = [Entry](repeating: Entry(), count: 6)
    private init() {}
    init?(_ packed: Data) {
        let extended = packed.count == Self.extendedSize
        guard extended || packed.count == Self.legacySize else { return nil }
        let bytes = Array(packed)
        for i in entries.indices {
            guard let action = BindingAction(rawValue: bytes[i*3]) else { return nil }
            let rgb = Wire.read(bytes, i*3+1, 2)
            guard rgb <= 0x8000 else { return nil }
            let at = Self.legacySize + i*2
            let shortcut = extended ? KeyShortcut(modifiers: bytes[at], usage: bytes[at+1]) : KeyShortcut()
            guard action == .shortcut ? shortcut.isValid : shortcut == KeyShortcut() else { return nil }
            entries[i] = Entry(action: action, color: rgb == 0x8000 ? nil : LightColor(packed: UInt16(rgb)), shortcut: shortcut)
        }
    }
    subscript(_ position: BoardPosition, _ key: BoardKey) -> Entry {
        get { entries[position.rawValue*2 + key.rawValue] }
        set { entries[position.rawValue*2 + key.rawValue] = newValue }
    }
    func action(_ position: BoardPosition, _ key: BoardKey, state: WireStatus?) -> BindingAction {
        let assigned = self[position, key].action
        if assigned != .factory { return assigned }
        switch (position, key) {
        case (.left, .key2): return .switchAndPair
        case (.center, .key2): return .voice
        case (.center, .key1):
            switch state?.key1Action {
            case .singleBackspace: return .singleErase
            case .noBackspace: return .cancel
            default: return .repeatErase
            }
        default: return .unassigned
        }
    }
    var frame: Data {
        entries.reduce(into: Data([14,0])) {
            $0.append($1.action.rawValue)
            $0.append(Wire.le(UInt32($1.color?.packed ?? 0x8000), 2))
        }
    }
    var canSave: Bool { entries.allSatisfy { $0.action != .shortcut || $0.shortcut.isValid } }
    func frames(supportsShortcuts: Bool) -> [Data] {
        guard supportsShortcuts else { return [frame] }
        let shortcuts = entries.reduce(into: Data([17,0])) {
            $0.append($1.shortcut.modifiers)
            $0.append($1.shortcut.usage)
        }
        var layout = frame
        layout[0] = 18
        return [shortcuts, layout]
    }
}

enum LightRole: UInt8, CaseIterable {
    case hold = 1, toggle, connected, pairing, recording, processing, ready, error, usbOffline
    var label: String {
        switch self {
        case .hold: "按住说"
        case .toggle: "点按录音"
        case .connected: "蓝牙已连接"
        case .pairing: "等待配对"
        case .recording: "录音中"
        case .processing: "正在处理"
        case .ready: "已输出文字"
        case .error: "发生错误"
        case .usbOffline: "USB 未就绪"
        }
    }
    var flashes: Bool { self == .pairing || self == .processing || self == .error }
}

struct LightColor: Equatable {
    let packed: UInt16
    init(packed: UInt16) { self.packed = packed }
    init(_ red: Int, _ green: Int, _ blue: Int) {
        packed = UInt16(max(0, min(31, red))) << 10 |
                 UInt16(max(0, min(31, green))) << 5 | UInt16(max(0, min(31, blue)))
    }
    var red: Int { Int((packed >> 10) & 31) }
    var green: Int { Int((packed >> 5) & 31) }
    var blue: Int { Int(packed & 31) }
    var isOff: Bool { packed == 0 }
}

struct LightPalette: Equatable {
    private var colors: [LightColor]
    static let defaults = LightPalette(colors: [
        .init(0,0,16), .init(13,0,20), .init(0,6,0), .init(0,12,26), .init(26,0,0),
        .init(24,12,0), .init(0,22,0), .init(24,0,0), .init(5,5,5)
    ])
    private init(colors: [LightColor]) { self.colors = colors }
    init?(_ data: Data) {
        let bytes = Array(data)
        guard bytes.count == 18 else { return nil }
        let values = stride(from: 0, to: bytes.count, by: 2).map { Wire.read(bytes, $0, 2) }
        guard values.allSatisfy({ $0 <= 0x7fff }) else { return nil }
        colors = values.map { LightColor(packed: UInt16($0)) }
    }
    subscript(role: LightRole) -> LightColor {
        get { colors[Int(role.rawValue)-1] }
        set { colors[Int(role.rawValue)-1] = newValue }
    }
    var frame: Data {
        colors.reduce(into: Data([11, 0])) { $0.append(Wire.le(UInt32($1.packed), 2)) }
    }
}

struct DeviceLights: Equatable {
    struct Lamp: Equatable {
        let role: LightRole?
        let color: LightColor
        let flashing: Bool
        var label: String {
            guard let role else { return "熄灭" }
            return "\(role.label) · \(color.isOff ? "熄灭" : flashing ? "闪烁" : "常亮")"
        }
    }
    let mode: Lamp
    let status: Lamp
    let palette: LightPalette

    init(state: WireStatus, palette: LightPalette) {
        let chosen: LightRole = state.preferredMode == 2 ? .toggle : .hold
        var modeRole: LightRole? = (state.mode == 1 || state.mode == 2) ? (state.usb ? chosen : .usbOffline) : nil
        var statusRole: LightRole? = state.authorized ? .connected : nil
        if state.pairing { modeRole = chosen; statusRole = .pairing }
        else if state.mode == 3 { modeRole = chosen; statusRole = chosen }
        else if state.mode == 4 { modeRole = nil; statusRole = nil }
        else if state.stage == 2 { statusRole = .recording }
        else if state.stage != 0 { statusRole = .processing }
        else if state.result != 0 { statusRole = .error }
        else if state.draft { statusRole = .ready }
        func lamp(_ role: LightRole?) -> Lamp {
            Lamp(role: role, color: role.map { palette[$0] } ?? LightColor(0,0,0), flashing: role?.flashes == true)
        }
        mode = lamp(modeRole); status = lamp(statusRole); self.palette = palette
    }

    init?(_ data: Data) {
        let bytes = Array(data)
        guard bytes.count == 20, let palette = LightPalette(Data(bytes.dropFirst(2))),
              bytes.prefix(2).allSatisfy({ $0 == 0 || LightRole(rawValue: $0 & 0x7f) != nil }) else { return nil }
        self.palette = palette
        func lamp(_ raw: UInt8) -> Lamp {
            let role = LightRole(rawValue: raw & 0x7f)
            return Lamp(role: role, color: role.map { palette[$0] } ?? LightColor(0,0,0), flashing: raw & 0x80 != 0)
        }
        mode = lamp(bytes[0])
        status = lamp(bytes[1])
    }
}

enum WireError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(s) = self { return s }; return nil }
}

// A successful board ACK extends the firmware's 25-second link lease. Reading a
// Swift status snapshot is not evidence that the board renewed it.
struct LinkHeartbeat {
    private enum Method { case probe, heartbeat, palettePage, unavailable }
    private var method = Method.probe
    private var lastWrite: TimeInterval?
    private var retryAt: TimeInterval = 0

    mutating func confirmedWrite(at now: TimeInterval) { lastWrite = now }

    func due(at now: TimeInterval, idle: Bool) -> Data? {
        guard let lastWrite, now - lastWrite >= 8, now >= retryAt else { return nil }
        switch method {
        case .probe, .heartbeat: return Wire.heartbeat
        // 2.04 accepts this read-only command only while idle. Do not use it
        // during a recording or touch the foreground palette-read state.
        case .palettePage: return idle ? Wire.readLights(0) : nil
        case .unavailable: return nil
        }
    }

    mutating func resolve(result: UInt8, at now: TimeInterval) {
        if result == 0 {
            if method == .probe { method = .heartbeat }
        } else if result == 2 {
            switch method {
            case .probe, .heartbeat: method = .palettePage; retryAt = now
            case .palettePage: method = .unavailable
            case .unavailable: break
            }
        } else {
            retryAt = now + 1
        }
    }
}

struct S3EncodingSwitch {
    private var previous: UInt8 = 0
    mutating func update(_ status: WireStatus?, strategy: UInt8) -> UInt8 {
        guard let count = status?.s3SwitchCount else { previous = 0; return strategy }
        let changes = (count &- previous) & 0x7f
        previous = count
        guard changes != 0 else { return strategy }
        // Mixed is available in the picker. Its first shortcut goes to ASCII.
        return (strategy == 0) == (changes % 2 == 1) ? 2 : 0
    }
}

enum Wire {
    // Returned only when the Mac ends a recording job with Skip(failed: true).
    static let recordingSkipped: UInt8 = 8

    static func le(_ value: UInt32, _ size: Int) -> Data {
        Data((0..<size).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
    }
    static func read(_ bytes: [UInt8], _ offset: Int, _ size: Int) -> UInt32 {
        (0..<size).reduce(0) { $0 | (UInt32(bytes[offset+$1]) << (8 * $1)) }
    }
    static func crc(_ data: Data) -> UInt32 {
        let state = data.reduce(UInt32.max) { crc, next in
            var v = crc ^ UInt32(next)
            for _ in 0..<8 { v = (v >> 1) ^ (v & 1 == 1 ? 0xedb8_8320 : 0) }
            return v
        }
        return ~state
    }
    static func op(_ opcode: UInt8, _ job: UInt32) -> Data { Data([opcode, 0]) + le(job, 4) }
    static func setVoiceMode(_ mode: DeviceVoiceMode) -> Data { Data([10, 0, 1, mode.rawValue]) }
    static func setKey1(_ action: DeviceKey1) -> Data { Data([10, 0, 2, action.rawValue]) }
    static func readLights(_ page: UInt8) -> Data { Data([12, 0, page]) }
    static func readBindings(_ page: UInt8, supportsShortcuts: Bool = false) -> Data {
        Data([supportsShortcuts ? 19 : 15, 0, page])
    }
    static let heartbeat = Data([13, 0])
    static let probeFastTyping = Data([16, 0])
    static let fastUnicodeSpeed: UInt8 = 3
    static func normalize(_ input: String) -> String {
        input.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }
    static func phraseFrames(_ text: String, id: UInt32, parent: UInt32?, strategy: UInt8,
                             speed: UInt8, space: Bool) throws -> [Data] {
        var frames = try frames((space ? " " : "") + text, job: id, strategy: strategy, speed: speed)
        if let parent {
            frames[0][0] = 22
            frames[0].append(le(parent, 4))
        }
        return frames
    }
    static func frames(_ text: String, job: UInt32, strategy: UInt8, speed: UInt8) throws -> [Data] {
        guard job != 0, strategy <= 3, speed <= fastUnicodeSpeed else { throw WireError.message("传输配置无效") }
        let data = Data(text.utf8)
        guard (1...1024).contains(data.count) else { throw WireError.message("请分段发送，每段最多 1024 个 UTF-8 字节。") }
        var strokes = 0
        for c in text.unicodeScalars {
            let v = c.value
            guard v >= 0x20, !(0x7f...0x9f).contains(v), v != 0x2028, v != 0x2029 else {
                throw WireError.message("文字中有制表符或控制字符，请在预览里清理。")
            }
            if strategy == 0 && v >= 0x7f { throw WireError.message("当前只允许 ASCII。验证目标应用后可改用 Unicode 策略。") }
            if strategy == 3 { strokes += v < 0x7f ? 1 : (v <= 0xffff ? 4 : 8) }
            else { strokes += (strategy == 2 || v >= 0x7f) ? String(v, radix: 16).count + 2 : 1 }
        }
        guard strokes <= 2048 else { throw WireError.message("本段按键太多，请分段。") }
        var result = [op(6, job) + le(UInt32(data.count), 2) + le(crc(data), 4) + Data([strategy, speed])]
        for offset in stride(from: 0, to: data.count, by: 12) {
            result.append(op(7, job) + le(UInt32(offset), 2) + data[offset..<min(offset+12, data.count)])
        }
        result.append(op(8, job))
        return result
    }
    static func describe(_ result: UInt8) -> String {
        switch result {
        case 0: "成功"
        case 1: "设备未授权或未开启配对"
        case 2: "数据包或校验无效"
        case 3: "设备已切换状态，请重试手势"
        case 4: "文本不适用于当前布局/Unicode 策略，或 Caps Lock 开启"
        case 5: "USB 输出中断；请检查目标应用里的文字"
        case 6: "已取消"
        case 7: "操作超时"
        case recordingSkipped: "没有可输入的录音，或识别未完成"
        case 9: "请插好 USB 并回到工作档"
        case 10: "DualKey 无法保存配置；原设置已保留"
        default: "设备错误 \(result)"
        }
    }
}
