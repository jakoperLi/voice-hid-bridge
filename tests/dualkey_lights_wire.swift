import Foundation

@main
enum LightsWireTest {
    static func main() {
        func readPacket() -> Data {
            let values = readLine()!.split(separator: " ").map { UInt8($0)! }
            precondition(values.count == 20)
            return Data(values)
        }
        let direct = DeviceLights(readPacket())!
        var joined = Data()
        var state: WireStatus?
        for page in UInt8(0)...4 {
            precondition(Wire.readLights(page) == Data([12, 0, page]))
            state = WireStatus(readPacket())!
            precondition(state!.ack == page + 1 && state!.ackResult == 0)
            precondition(state!.progress == 0 && state!.total == 0)
            joined.append(state!.palettePage)
        }
        precondition(joined.suffix(2) == Data([0, 0]))
        let palette = LightPalette(Data(joined.prefix(18)))!
        precondition(palette[.toggle] == LightColor(5, 24, 27) && palette[.usbOffline] == LightColor(31, 5, 0))
        precondition(direct == DeviceLights(state: state!, palette: palette))
        var layoutBytes = Data()
        for page in UInt8(0)...4 {
            precondition(Wire.readBindings(page) == Data([15, 0, page]))
            let reply = WireStatus(readPacket())!
            precondition(reply.ack == page + 6 && reply.ackResult == 0)
            layoutBytes.append(reply.palettePage)
        }
        precondition(layoutBytes.suffix(2) == Data([0,0]))
        let layout = DeviceBindings(Data(layoutBytes.prefix(18)))!
        precondition(layout.action(.left, .key2, state: state) == .switchAndPair)
        precondition(layout.action(.left, .key1, state: state) == .unassigned)
        precondition(layout.action(.right, .key2, state: state) == .unassigned)
        precondition(layout.action(.right, .key1, state: state) == .voice)
        precondition(layout[.right,.key1].color == LightColor(3,13,23))
        precondition(layout.frame == Data([14,0]) + layoutBytes.prefix(18))
        var shortcutLayoutBytes = Data()
        for page in UInt8(0)...7 {
            precondition(Wire.readBindings(page, supportsShortcuts: true) == Data([19,0,page]))
            let reply = WireStatus(readPacket())!
            precondition(reply.ack == page + 11 && reply.ackResult == 0)
            shortcutLayoutBytes.append(reply.palettePage)
        }
        precondition(shortcutLayoutBytes.suffix(2) == Data([0,0]))
        let packed = Data(shortcutLayoutBytes.prefix(DeviceBindings.extendedSize))
        var shortcuts = DeviceBindings(packed)!
        precondition(shortcuts[.left,.key1].action == .shortcut)
        precondition(shortcuts[.left,.key1].shortcut == KeyShortcut(modifiers: 3, usage: 0x0e))
        precondition(shortcuts[.left,.key1].shortcut.label == "Ctrl+Shift+K")
        precondition(shortcuts[.right,.key1] == layout[.right,.key1])
        precondition(shortcuts.frames(supportsShortcuts: true) == [
            Data([17,0]) + packed.suffix(DeviceBindings.shortcutSize),
            Data([18,0]) + packed.prefix(DeviceBindings.legacySize)
        ])
        precondition(DeviceBindings(Data(packed.prefix(DeviceBindings.legacySize))) == nil)
        var invalid = packed
        invalid[DeviceBindings.legacySize+2] = 0x10
        precondition(DeviceBindings(invalid) == nil)
        shortcuts[.left,.key1].shortcut.usage = 0
        precondition(!shortcuts.canSave)
        let idle = state!
        func withBytes(_ original: WireStatus, _ changes: [(Int, UInt8)]) -> WireStatus {
            var bytes = original.bytes
            for (index, value) in changes { bytes[index] = value }
            return WireStatus(Data(bytes))!
        }
        let idleReply = withBytes(idle, [(14, 7), (15, 21), (18, 25), (19, 3)])
        precondition(idle != idleReply && idle.hasSamePresentation(as: idleReply))
        precondition(!idle.hasSamePresentation(as: withBytes(idle, [(3, idle.bytes[3] ^ 8)])))
        precondition(!idle.hasSamePresentation(as: withBytes(idle, [(4, idle.preferredMode == 1 ? 2 : 1)])))
        let sending = withBytes(idle, [(2, 4), (14, 1), (16, 8)])
        precondition(!sending.hasSamePresentation(as: withBytes(sending, [(14, 2)])))
        precondition(sending.hasSamePresentation(as: withBytes(sending, [(18, 26)])))

        var heartbeat = LinkHeartbeat()
        precondition(heartbeat.due(at: 80, idle: true) == nil)
        heartbeat.confirmedWrite(at: 100)
        precondition(heartbeat.due(at: 107, idle: true) == nil)
        precondition(heartbeat.due(at: 108, idle: false) == Data([13, 0]))
        heartbeat.resolve(result: 2, at: 108) // Firmware 2.04: use the idle-only, read-only page.
        precondition(heartbeat.due(at: 108, idle: false) == nil)
        precondition(heartbeat.due(at: 108, idle: true) == Data([12, 0, 0]))
        heartbeat.resolve(result: 3, at: 108) // A physical button can start a job during the write.
        precondition(heartbeat.due(at: 108.5, idle: true) == nil)
        precondition(heartbeat.due(at: 109, idle: true) == Data([12, 0, 0]))
        heartbeat.confirmedWrite(at: 109)
        heartbeat.resolve(result: 0, at: 109)
        precondition(heartbeat.due(at: 116, idle: true) == nil)
        precondition(heartbeat.due(at: 117, idle: true) == Data([12, 0, 0]))

        heartbeat = LinkHeartbeat()
        heartbeat.confirmedWrite(at: 100)
        heartbeat.confirmedWrite(at: 108)
        heartbeat.resolve(result: 0, at: 108) // Firmware 2.05: probe acknowledged.
        precondition(heartbeat.due(at: 116, idle: false) == Data([13, 0]))

        let domain = "DualKeyVoiceTypingTest.\(UUID())"
        let prefs = UserDefaults(suiteName: domain)!
        defer { prefs.removePersistentDomain(forName: domain) }
        precondition(TypingPace.restored(prefs) == .automatic)
        prefs.set(0, forKey: "speed")
        precondition(TypingPace.restored(prefs) == .automatic)
        prefs.set(1, forKey: "speed")
        precondition(TypingPace.restored(prefs) == .balanced)
        prefs.set(2, forKey: "speed")
        precondition(TypingPace.restored(prefs) == .legacyFast)
        prefs.set(0, forKey: "typingPace")
        precondition(TypingPace.restored(prefs) == .stable)
        precondition(Wire.probeFastTyping == Data([16, 0]))
        for pace in TypingPace.allCases {
            let expected = pace == .automatic ? Wire.fastUnicodeSpeed : pace.rawValue
            precondition(pace.wireValue(supportsFastUnicode: true) == expected)
            precondition(pace.wireValue(supportsFastUnicode: false) == (pace == .automatic ? 2 : expected))
        }
        let fast = try! Wire.frames("中Aa!!", job: 1, strategy: 1, speed: Wire.fastUnicodeSpeed)
        precondition(fast[0][13] == 3 && (try? Wire.frames("中", job: 1, strategy: 1, speed: 4)) == nil)
        print("LED snapshot: firmware and Mac agree on dedicated and status fallback data")
        print("Status presentation: ACKs and idle palette pages do not trigger updates; progress and mode do")
        print("Heartbeat: acknowledged writes defer the next ping; 2.04 falls back in idle, 2.05 can ping while recording")
        print("Bindings: firmware and Mac agree on all three switch positions, key order, action, and RGB")
        print("Shortcuts: firmware and Mac agree on the extended layout, modifiers, and key usage")
        print("Typing pace: default fast on capable firmware, 5 ms fallback, compatibility overrides")
    }
}
