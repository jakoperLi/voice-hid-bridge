import Foundation
import CoreBluetooth
import Security
import os

private let serviceID = CBUUID(string: "BA361745-D28B-4902-A5B8-646D6C2421A0")
private let writeID = CBUUID(string: "BA361745-D28B-4902-A5B8-646D6C2421A1")
private let statusID = CBUUID(string: "BA361745-D28B-4902-A5B8-646D6C2421A2")
private let lightsID = CBUUID(string: "BA361745-D28B-4902-A5B8-646D6C2421A3")
private let bluetoothLog = Logger(subsystem: "local.voicehidbridge.dualkeyvoice", category: "lights")
private let connectionLog = Logger(subsystem: "local.voicehidbridge.dualkeyvoice", category: "connection")

private enum Keychain {
    static func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.voice-hid-bridge.dualkey", kSecAttrAccount as String: id.uuidString]
    }
    static func load(_ id: UUID) -> Data? {
        var q = query(id); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let token = result as? Data, token.count == 16 else { return nil }
        return token
    }
    static func create(_ id: UUID) throws -> Data {
        if let old = load(id) { return old }
        var bytes = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw WireError.message("无法生成配对密钥")
        }
        let data = Data(bytes)
        var q = query(id); q[kSecValueData as String] = data
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else {
            throw WireError.message("无法保存配对密钥。请检查 Mac 钥匙串权限。")
        }
        return data
    }
}

final class Radio: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    var onMessage: (String) -> Void = { _ in }
    var onStatus: (WireStatus?) -> Void = { _ in }
    var onLights: (DeviceLights?) -> Void = { _ in }
    var onLightsMessage: (String) -> Void = { _ in }
    var onBindings: (DeviceBindings?) -> Void = { _ in }
    var onBindingsUnavailable: (Bool) -> Void = { _ in }
    private(set) var status: WireStatus?
    private(set) var supportsParts = false
    private(set) var supportsFastUnicode = false
    // Try the extended keyboard layout first. Unrecognized opcodes fall back to the original layout.
    private(set) var supportsShortcuts = true
    var busy: Bool { active?.isHeartbeat == false || queuedAfterHeartbeat != nil }
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?, statusChar: CBCharacteristic?, lightsChar: CBCharacteristic?
    private var timer: Timer?
    private var reading = false, tryingAuth = false, reconnecting = false
    private var pendingLightsRead: UInt?
    private var lightsGeneration: UInt = 0
    private var nextLights: TimeInterval = 0
    private var nextBindings: TimeInterval = 0
    private var bindingPages = Data()
    private var confirmedPalette: LightPalette?
    private var palettePages = Data()
    private var fallbackUnavailable = false
    private var directReadUnavailable = false
    private var repeatedDiscovery = false
    private var heartbeat = LinkHeartbeat()
    private var sessionAuthorized = false, seededSequence = false
    private var tryRemembered = true, allowOtherDevices = false
    private var retryAfter: TimeInterval = 0, nextConnectedLookup: TimeInterval = 0
    private var isShuttingDown = false
    private var seq: UInt8 = 0
    private var connectDeadline: TimeInterval = 0, readDeadline: TimeInterval = 0
    private var manual: UInt32 = 0x8000_0000
    private struct Transfer {
        var frames: [Data]
        var idx = 0
        var seq: UInt8 = 0
        var attReady = false
        var deadline: TimeInterval = 0
        let isHeartbeat: Bool
        let finished: (UInt8) -> Void
    }
    private var active: Transfer?
    private var queuedAfterHeartbeat: Transfer?
    private var remembered: UUID? {
        get { UserDefaults.standard.string(forKey: "DualKeyPeripheral").flatMap(UUID.init(uuidString:)) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: "DualKeyPeripheral") }
    }
    private var time: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func start() {
        central = CBCentralManager(delegate: self, queue: nil)
        let poll = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in self?.pump() }
        timer = poll
        RunLoop.main.add(poll, forMode: .common)
    }
    func shutdown() {
        isShuttingDown = true
        timer?.invalidate(); central?.stopScan()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
    }
    private var excluded: UUID?
    func findOtherKeyboard() {
        excluded = sessionAuthorized ? peripheral?.identifier : remembered
        tryRemembered = false; allowOtherDevices = true
        retryAfter = 0; nextConnectedLookup = 0
        if peripheral != nil { disconnect("正在搜索其他键盘…") }
        else if central.state == .poweredOn { central.stopScan(); scan() }
    }
    func reconnect() {
        excluded = nil
        // Searching is not unpairing. Only successful authentication changes the saved device.
        tryRemembered = true; allowOtherDevices = true
        retryAfter = 0; nextConnectedLookup = 0
        if peripheral != nil { disconnect("正在重新连接 DualKey…") }
        else if central.state == .poweredOn {
            central.stopScan()
            scan()
        }
    }
    func pair() {
        guard !busy, status?.pairing == true, let peripheral else {
            onMessage("拨到左档，按住 Key2 至少 2 秒后松手，等配对灯闪。"); return
        }
        do {
            let token = try Keychain.create(peripheral.identifier)
            tryingAuth = true
            send([Data([2,0]) + token]) { [weak self] code in
                if code == 0 { self?.finishAuthorization(peripheral, message: self?.status?.isESPKeyboard == true ? "ESP-KeyBoard 配对完成" : "配对完成，请拨回中档") }
                else { self?.onMessage(Wire.describe(code)) }
            }
        } catch { onMessage(error.localizedDescription) }
    }
    private func finishAuthorization(_ device: CBPeripheral, message: String) {
        guard device === peripheral, status?.authorized == true else { return }
        excluded = nil; remembered = device.identifier; allowOtherDevices = false
        if status?.stage != 0 || status?.draft == true || status?.configuredEnter == true {
            // A system-level link can outlive the app. Clear any unfinished prior job before exposing it.
            send([Wire.op(9, 0)]) { [weak self] code in
                guard let self, device === self.peripheral else { return }
                guard code == 0 else { self.disconnect("无法清理上次的输入状态，正在重连"); return }
                self.beginSession(message)
            }
        } else {
            beginSession(message)
        }
    }
    private func beginSession(_ message: String) {
        send([Data([21, 0])]) { [weak self] code in
            guard let self, self.status?.authorized == true else { return }
            self.supportsParts = code == 0
            self.checkTypingSpeed(message)
        }
    }
    private func checkTypingSpeed(_ message: String) {
        // Query once per connection before exposing it to the App. Older
        // firmware acknowledges an unknown opcode with BadFrame.
        send([Wire.probeFastTyping]) { [weak self] code in
            guard let self, self.status?.authorized == true else { return }
            self.supportsFastUnicode = code == 0
            if self.status?.isESPKeyboard == true {
                self.send([Data([20, 0])]) { [weak self] result in
                    guard let self, self.status?.authorized == true else { return }
                    self.sessionAuthorized = true
                    self.onMessage(result == 0 ? message : "S3 已连接 · 旧固件仅支持手动发送")
                }
            } else {
                self.sessionAuthorized = true
                self.onMessage(message)
            }
        }
    }
    func manualID() -> UInt32 { manual &+= 1; return manual }
    func requestBindingsRefresh() { nextBindings = 0; bindingPages.removeAll() }
    func requestLightsRefresh() {
        lightsGeneration &+= 1
        nextLights = 0; palettePages.removeAll()
        // Keep showing the last confirmed colors until the new palette is read.
    }
    func retryLights() {
        guard sessionAuthorized else { return }
        repeatedDiscovery = false; directReadUnavailable = false; fallbackUnavailable = false
        requestLightsRefresh()
        onLightsMessage("")
    }
    @discardableResult func send(_ frames: [Data], finished: @escaping (UInt8) -> Void) -> Bool {
        guard !frames.isEmpty, writeChar != nil, statusChar != nil else { return false }
        let transfer = Transfer(frames: frames, isHeartbeat: false, finished: finished)
        if let active {
            guard active.isHeartbeat && queuedAfterHeartbeat == nil else { return false }
            // Keep ATT transactions ordered but let a user action wait for the short heartbeat ACK.
            queuedAfterHeartbeat = transfer
            return true
        }
        active = transfer
        writeNext(); return true
    }
    func cancel() {
        guard status?.authorized == true else { return }
        // Never interleave a cancel with an outstanding text packet; disconnect freezes the device immediately.
        if busy { disconnect("已取消传输；重新连线后不会重发") }
        else { send([Wire.op(9, 0)]) { [weak self] _ in self?.onMessage("已取消") } }
    }
    private func scan() {
        guard !isShuttingDown, central?.state == .poweredOn, peripheral == nil, time >= retryAfter else { return }
        let saved = remembered
        if time >= nextConnectedLookup {
            nextConnectedLookup = time + 3
            let existing = central.retrieveConnectedPeripherals(withServices: [serviceID]).filter { $0.identifier != excluded }
            if let device = existing.first(where: { $0.identifier == saved }) ??
                ((saved == nil || allowOtherDevices) ? existing.first : nil) {
                connect(device)
                return
            }
        }
        if tryRemembered && excluded == nil {
            tryRemembered = false
            if let saved, let device = central.retrievePeripherals(withIdentifiers: [saved]).first {
                connect(device)
                return
            }
        }
        if !central.isScanning {
            onMessage(saved != nil && !allowOtherDevices
                ? "正在重连上次的键盘。换设备请点「搜索其他键盘」。"
                : "首次配对请按住 2 秒后松开。DualKey 用左档 Key2，ESP-KeyBoard 用 Fn 和左右 Shift。")
            central.scanForPeripherals(withServices: [serviceID])
        }
    }
    private func connect(_ device: CBPeripheral) {
        guard peripheral == nil, !isShuttingDown else { return }
        peripheral = device; tryingAuth = false; reconnecting = false
        sessionAuthorized = false; seededSequence = false
        seq = 0; manual = 0x8000_0000
        connectDeadline = time + 8; device.delegate = self
        central.stopScan(); central.connect(device)
        onMessage(device.identifier == remembered ? "正在重连 DualKey…" : "正在连接 DualKey…")
    }
    private func pump() {
        if let active, time >= active.deadline { disconnect("板端回执超时；请检查目标文字，本段不会重发"); return }
        if reading && time >= readDeadline { disconnect("蓝牙状态读取超时"); return }
        if pendingLightsRead != nil && time >= readDeadline {
            pendingLightsRead = nil
            directReadUnavailable = true
            nextLights = 0
            onLightsMessage("灯光读取超时，正在尝试备用读取。")
            bluetoothLog.error("Dedicated LED read did not return")
        }
        if statusChar == nil && peripheral != nil && time >= connectDeadline { disconnect("连接 DualKey 超时"); return }
        if active == nil, !reading, pendingLightsRead == nil, sessionAuthorized,
           let frame = heartbeat.due(at: time, idle: status?.stage == 0) {
            active = Transfer(frames: [frame], isHeartbeat: true) { [weak self] result in
                guard let self, self.sessionAuthorized else { return }
                self.heartbeat.resolve(result: result, at: self.time)
                let opcode = frame[0]
                connectionLog.info("Board heartbeat opcode \(opcode, privacy: .public) result \(result, privacy: .public)")
            }
            writeNext()
            return
        }
        if active == nil, !reading, pendingLightsRead == nil, sessionAuthorized, status?.stage == 0,
           status?.isESPKeyboard != true, time >= nextBindings {
            readBindingsPage()
            return
        }
        if active == nil, !reading, pendingLightsRead == nil, sessionAuthorized, status?.isESPKeyboard != true, time >= nextLights, let peripheral {
            if let lightsChar, !directReadUnavailable {
                pendingLightsRead = lightsGeneration; readDeadline = time + 1.5
                peripheral.readValue(for: lightsChar)
                return
            }
            if status?.key1Action != nil {
                if lightsChar == nil && !repeatedDiscovery,
                   let service = peripheral.services?.first(where: { $0.uuid == serviceID }) {
                    repeatedDiscovery = true
                    nextLights = time + 0.5
                    bluetoothLog.info("LED characteristic missing; refreshing characteristic discovery")
                    peripheral.discoverCharacteristics([lightsID], for: service)
                } else if status?.stage == 0 && !fallbackUnavailable {
                    readPalettePage()
                    return
                }
            }
        }
        if active?.attReady != false { readStatus() }
        if peripheral == nil { scan() }
    }
    private func readPalettePage() {
        let page = UInt8(palettePages.count / 4)
        let generation = lightsGeneration
        nextLights = time + 0.16
        send([Wire.readLights(page)]) { [weak self] code in
            guard let self, self.sessionAuthorized, generation == self.lightsGeneration else { return }
            if code == 2 {
                self.fallbackUnavailable = true
                self.nextLights = .infinity
                self.onLightsMessage("蓝牙未提供灯光接口。请升级到固件 2.04 后重试。")
                bluetoothLog.error("LED characteristic and status fallback unavailable")
                return
            }
            guard code == 0, let status = self.status, status.stage == 0 else {
                self.palettePages.removeAll()
                self.nextLights = self.time + 0.5
                return
            }
            self.palettePages.append(status.palettePage)
            if page == 4 {
                if self.palettePages.suffix(2).allSatisfy({ $0 == 0 }),
                   let palette = LightPalette(Data(self.palettePages.prefix(18))) {
                    self.confirmedPalette = palette
                    self.onLights(DeviceLights(state: status, palette: palette))
                    self.onLightsMessage("")
                    bluetoothLog.info("LED palette read through the status characteristic")
                    self.nextLights = .infinity
                } else {
                    self.onLightsMessage("灯光配色数据无效，正在重试。")
                    self.nextLights = self.time + 1
                }
                self.palettePages.removeAll()
            }
        }
    }
    private func readBindingsPage() {
        let page = UInt8(bindingPages.count / 4)
        let size = supportsShortcuts ? DeviceBindings.extendedSize : DeviceBindings.legacySize
        nextBindings = time + 0.16
        send([Wire.readBindings(page, supportsShortcuts: supportsShortcuts)]) { [weak self] code in
            guard let self, self.sessionAuthorized else { return }
            if code == 2 {
                if self.supportsShortcuts {
                    self.supportsShortcuts = false
                    self.requestBindingsRefresh()
                    return
                }
                self.nextBindings = .infinity
                self.onBindingsUnavailable(true)
                return
            }
            guard code == 0, let status = self.status, status.stage == 0 else {
                self.bindingPages.removeAll()
                self.nextBindings = self.time + 0.5
                return
            }
            self.bindingPages.append(status.palettePage)
            guard self.bindingPages.count >= size else { return }
            if self.bindingPages.suffix(2) == Data([0,0]),
               let bindings = DeviceBindings(Data(self.bindingPages.prefix(size))) {
                self.nextBindings = .infinity
                self.onBindings(bindings)
            } else { self.nextBindings = self.time + 1 }
            self.bindingPages.removeAll()
        }
    }
    private func readStatus() {
        guard !reading, pendingLightsRead == nil, let peripheral, let statusChar else { return }
        reading = true; readDeadline = time + 17; peripheral.readValue(for: statusChar)
    }
    private func writeNext() {
        guard var job = active, let peripheral, let writeChar else { return }
        var frame = job.frames[job.idx]; seq = seq == 255 ? 1 : seq+1
        frame[1] = seq; job.seq = seq; job.attReady = false; job.deadline = time + 7; active = job
        peripheral.writeValue(frame, for: writeChar, type: .withResponse)
    }
    private func disconnect(_ reason: String) {
        guard let peripheral, !reconnecting else { return }
        connectionLog.info("Closing DualKey connection: \(reason, privacy: .public)")
        onMessage(reason)
        reconnecting = true
        connectDeadline = time + 60
        clearCharacteristics()
        invalidateTransfers()
        central.cancelPeripheralConnection(peripheral)
    }
    func centralManagerDidUpdateState(_ manager: CBCentralManager) {
        switch manager.state {
        case .poweredOn:
            nextConnectedLookup = 0; tryRemembered = true; scan()
        case .unauthorized, .poweredOff, .unsupported, .resetting:
            if let peripheral { resetConnection(peripheral) }
            switch manager.state {
            case .unauthorized: onMessage("请在系统设置 → 隐私与安全性 → 蓝牙里允许 DualKey Voice。")
            case .poweredOff: onMessage("请打开 Mac 蓝牙。")
            case .unsupported: onMessage("这台 Mac 不支持 BLE。")
            default: onMessage("Mac 蓝牙正在重启，将自动重连。")
            }
        default: break
        }
    }
    func centralManager(_ manager: CBCentralManager, didDiscover device: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        guard device.identifier != excluded else { return }
        if let saved = remembered, !allowOtherDevices, saved != device.identifier {
            if peripheral == nil { onMessage("发现另一台语音键盘，点「搜索其他键盘」切换。") }
            return
        }
        connect(device)
    }
    func centralManager(_ manager: CBCentralManager, didConnect device: CBPeripheral) {
        guard device === peripheral, !reconnecting, !isShuttingDown else { return }
        connectDeadline = time + 8
        device.discoverServices([serviceID])
    }
    func centralManager(_ manager: CBCentralManager, didFailToConnect device: CBPeripheral, error: Error?) {
        centralManager(manager, didDisconnectPeripheral: device, error: error)
    }
    func centralManager(_ manager: CBCentralManager, didDisconnectPeripheral device: CBPeripheral, error: Error?) {
        guard device === peripheral, !isShuttingDown else { return }
        let intentional = reconnecting
        connectionLog.info("DualKey disconnected (requested: \(intentional, privacy: .public), code: \((error as NSError?)?.code ?? 0, privacy: .public))")
        resetConnection(device)
        if !intentional { onMessage("蓝牙断开，正在重连。未完成的输入不会重发。") }
    }
    private func resetConnection(_ device: CBPeripheral) {
        guard device === peripheral else { return }
        device.delegate = nil
        peripheral = nil; clearCharacteristics()
        invalidateTransfers()
        retryAfter = time + 0.5
        // Give fresh advertisements priority over an OS connection that just failed.
        if !tryRemembered { nextConnectedLookup = time + 4 }
    }
    private func invalidateTransfers() {
        let job = active, queued = queuedAfterHeartbeat
        active = nil; queuedAfterHeartbeat = nil; status = nil; sessionAuthorized = false; supportsFastUnicode = false; supportsParts = false
        onStatus(nil)
        job?.finished(7)
        queued?.finished(7)
    }
    private func clearCharacteristics() {
        writeChar = nil; statusChar = nil; lightsChar = nil
        reading = false; pendingLightsRead = nil
        supportsShortcuts = true
        requestBindingsRefresh()
        onBindings(nil)
        onBindingsUnavailable(false)
        requestLightsRefresh()
        repeatedDiscovery = false; directReadUnavailable = false; fallbackUnavailable = false
        heartbeat = LinkHeartbeat()
        confirmedPalette = nil
        onLights(nil)
        onLightsMessage("")
    }
    func peripheral(_ device: CBPeripheral, didDiscoverServices error: Error?) {
        guard device === peripheral, !reconnecting else { return }
        guard error == nil, let service = device.services?.first(where: { $0.uuid == serviceID }) else {
            disconnect("没有找到合版服务，请确认已烧录 Voice Bridge 固件"); return
        }
        device.discoverCharacteristics(nil, for: service)
    }
    func peripheral(_ device: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard device === peripheral, !reconnecting else { return }
        if statusChar != nil {
            if error == nil, let lights = service.characteristics?.first(where: { $0.uuid == lightsID && $0.properties.contains(.read) }) {
                lightsChar = lights
                directReadUnavailable = false
                requestLightsRefresh()
            }
            return
        }
        guard error == nil, let chars = service.characteristics,
              let write = chars.first(where: { $0.uuid == writeID && $0.properties.contains(.write) }),
              let status = chars.first(where: { $0.uuid == statusID && $0.properties.contains(.read) }),
              device.maximumWriteValueLength(for: .withResponse) >= 20 else {
            disconnect("设备的蓝牙收发能力不符合要求"); return
        }
        lightsChar = chars.first { $0.uuid == lightsID && $0.properties.contains(.read) }
        writeChar = write; statusChar = status; readStatus()
    }
    func peripheral(_ device: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard device === peripheral, invalidatedServices.contains(where: { $0.uuid == serviceID }) else { return }
        disconnect("DualKey 蓝牙服务已更新，正在重新连接…")
    }
    func peripheral(_ device: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard device === peripheral, characteristic.uuid == writeID, active != nil else { return }
        if let error { disconnect("蓝牙写入失败：\(error.localizedDescription)"); return }
        active?.attReady = true; readStatus()
    }
    func peripheral(_ device: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard device === peripheral, !reconnecting else { return }
        if characteristic === lightsChar {
            guard let generation = pendingLightsRead else { return }
            pendingLightsRead = nil
            if sessionAuthorized && generation == lightsGeneration {
                if error == nil, let lights = characteristic.value.flatMap(DeviceLights.init) {
                    directReadUnavailable = false
                    confirmedPalette = lights.palette
                    nextLights = .infinity
                    onLights(lights)
                    onLightsMessage("")
                } else {
                    directReadUnavailable = true
                    nextLights = 0
                    onLightsMessage("灯光接口未返回有效数据，正在尝试备用读取。")
                    bluetoothLog.error("Dedicated LED read failed: \(error?.localizedDescription ?? "invalid snapshot", privacy: .public)")
                }
            }
            if active?.attReady == true { readStatus() }
            return
        }
        guard characteristic === statusChar else { return }
        reading = false
        guard error == nil, let bytes = characteristic.value, let s = WireStatus(bytes) else {
            disconnect("设备状态读取失败，请检查蓝牙授权和配对。\(error?.localizedDescription ?? "")"); return
        }
        status = s
        if !seededSequence { seq = s.ack; seededSequence = true }
        if var transfer = active, transfer.attReady && s.ack == transfer.seq {
            if s.ackResult == 0 { heartbeat.confirmedWrite(at: time) }
            transfer.idx += 1
            if s.ackResult != 0 || transfer.idx >= transfer.frames.count {
                active = nil; transfer.finished(s.ackResult)
                if transfer.isHeartbeat, let queued = queuedAfterHeartbeat {
                    queuedAfterHeartbeat = nil; active = queued; writeNext()
                }
            } else { active = transfer; writeNext() }
        }
        if !sessionAuthorized && !tryingAuth && !busy {
            tryingAuth = true
            if let token = Keychain.load(device.identifier) {
                send([Data([1,0])+token]) { [weak self] code in
                    if code == 0 { self?.finishAuthorization(device, message: s.isESPKeyboard ? "ESP-KeyBoard 已连接" : "DualKey 已连接") }
                    else { self?.onMessage("请先在板上开启配对，再点 App 的配对按钮。") }
                }
            } else { onMessage(s.isESPKeyboard ? "同时按住 Fn 和左右 Shift 两秒，松开后点「配对此设备」。" : "等待配对：配对灯闪烁后，点击「配对此设备」。") }
        }
        if device === peripheral && !reconnecting {
            onStatus(sessionAuthorized ? s : s.withoutAuthorization())
            if sessionAuthorized, let confirmedPalette { onLights(DeviceLights(state: s, palette: confirmedPalette)) }
        }
    }
}
