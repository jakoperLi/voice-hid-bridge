import CoreBluetooth
import Darwin
import Dispatch
import Foundation

let serviceUUID = CBUUID(string: "BA361745-D28B-4902-A5B8-646D6C2411A0")
let inputUUID = CBUUID(string: "BA361745-D28B-4902-A5B8-646D6C2411A1")
let receiptUUID = CBUUID(string: "BA361745-D28B-4902-A5B8-646D6C2411A2")
let fixture = "中文测试 Scala NoC RC32 Kalman — 你好，DualKey ☕\n第二行 dependency / package"

func littleEndian(_ n: UInt32, _ count: Int) -> Data {
    Data((0..<count).map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) })
}

func readLE(_ bytes: ArraySlice<UInt8>) -> UInt32 {
    bytes.enumerated().reduce(0) { $0 | (UInt32($1.element) << ($1.offset * 8)) }
}

func crc32(_ data: Data) -> UInt32 {
    var crc: UInt32 = 0xffff_ffff
    for byte in data {
        crc ^= UInt32(byte)
        for _ in 0..<8 { crc = (crc >> 1) ^ ((crc & 1) == 1 ? 0xedb8_8320 : 0) }
    }
    return ~crc
}

func makeFrames(id: UInt32, payload: Data) -> [Data] {
    precondition(id != 0 && (1...2048).contains(payload.count))
    let identifier = littleEndian(id, 4)
    var frames = [Data([1]) + identifier + littleEndian(UInt32(payload.count), 2)]
    for offset in stride(from: 0, to: payload.count, by: 13) {
        frames.append(Data([2]) + identifier + littleEndian(UInt32(offset), 2)
                      + payload[offset..<min(offset + 13, payload.count)])
    }
    frames.append(Data([3]) + identifier)
    return frames
}

final class Probe: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private let id = UInt32.random(in: 1...UInt32.max)
    private let payload = Data(fixture.utf8)
    private lazy var frames = makeFrames(id: id, payload: payload)
    private var central: CBCentralManager!
    private var device: CBPeripheral?
    private var input: CBCharacteristic?
    private var receipt: CBCharacteristic?
    private var next = 0
    private var inFlight = false
    private var waitingForReceipt = false
    private var phase = "等待 macOS 蓝牙"
    private let started = Date()
    private var result: Int32?

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    private func finish(_ message: String, success: Bool = false) {
        guard result == nil else { return }
        let status: Int32 = success ? 0 : 1
        result = status
        print(message)
        if central.isScanning { central.stopScan() }
        if let device { central.cancelPeripheralConnection(device) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { exit(status) }
    }

    func expire() {
        guard result == nil else { return }
        finish("超时：\(phase)（蓝牙状态 \(central.state.rawValue)，授权 \(CBManager.authorization.rawValue)）。没有重发。")
    }

    func centralManagerDidUpdateState(_ manager: CBCentralManager) {
        guard result == nil else { return }
        switch manager.state {
        case .poweredOn:
            if device == nil && !manager.isScanning {
                phase = "寻找刷有 BLE 测试版的 DualKey"
                print(phase)
                manager.scanForPeripherals(withServices: [serviceUUID])
            }
        case .poweredOff: finish("请先打开 Mac 的蓝牙。")
        case .unauthorized: finish("Mac 未授权蓝牙。请检查“隐私与安全性 → 蓝牙”。")
        case .unsupported: finish("这台 Mac 无法使用所需的 BLE 功能。")
        case .resetting, .unknown: break
        @unknown default: finish("无法识别的蓝牙状态。")
        }
    }

    func centralManager(_ manager: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard result == nil, device == nil,
              advertisementData[CBAdvertisementDataLocalNameKey] as? String == "VHBProbe" else { return }
        device = peripheral
        peripheral.delegate = self
        phase = "连接 DualKey"
        manager.stopScan()
        manager.connect(peripheral)
    }

    func centralManager(_ manager: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard result == nil else { return }
        phase = "读取设备的测试服务"
        peripheral.discoverServices([serviceUUID])
    }

    func centralManager(_ manager: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        finish("连接失败：\(error?.localizedDescription ?? "没有连接到设备")")
    }

    func centralManager(_ manager: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        finish("测试期间蓝牙断开；未自动重发。")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard result == nil else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else {
            return finish("未找到预期的测试服务。")
        }
        peripheral.discoverCharacteristics([inputUUID, receiptUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard result == nil, input == nil else { return }
        guard error == nil, let rx = service.characteristics?.first(where: { $0.uuid == inputUUID }),
              let ack = service.characteristics?.first(where: { $0.uuid == receiptUUID }),
              rx.properties.contains(.write), ack.properties.contains(.read),
              peripheral.maximumWriteValueLength(for: .withResponse) >= 20 else {
            return finish("设备未提供预期的收发能力。")
        }
        input = rx
        receipt = ack
        phase = "等待分包写入回执"
        print("发送内置中英文样本：\(payload.count) UTF-8 字节，\(frames.count) 个包。")
        writeNext(peripheral)
    }

    private func writeNext(_ peripheral: CBPeripheral) {
        guard result == nil, !inFlight, let input, let receipt else { return }
        if next == frames.count {
            phase = "读取板端最终校验结果"
            waitingForReceipt = true
            peripheral.readValue(for: receipt)
        } else {
            inFlight = true
            peripheral.writeValue(frames[next], for: input, type: .withResponse)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard result == nil, inFlight, characteristic.uuid == inputUUID else { return }
        if let error { return finish("包 \(next + 1) 写入失败：\(error.localizedDescription)") }
        inFlight = false
        next += 1
        writeNext(peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard result == nil, waitingForReceipt, characteristic.uuid == receiptUUID else { return }
        guard error == nil, let value = characteristic.value, value.count == 12 else {
            return finish("没有收到有效的板端回执。")
        }
        let bytes = Array(value)
        let size = readLE(bytes[6..<8])
        let checksum = readLE(bytes[8..<12])
        guard bytes[0] == 1, bytes[1] == 2, readLE(bytes[2..<6]) == id,
              size == UInt32(payload.count), checksum == crc32(payload) else {
            return finish("板端没有确认此样本，或字节校验不一致（状态 \(bytes[1])，收到 \(size) 字节）。")
        }
        let hex = String(format: "%08X", checksum)
        let elapsed = String(format: "%.2f", Date().timeIntervalSince(started))
        finish("通过：ESP32 确认收到 \(size) 字节，CRC32 \(hex) 一致（\(elapsed) 秒，含扫描和连接）。", success: true)
    }
}

switch Array(CommandLine.arguments.dropFirst()) {
case ["--self-test"]:
    let payload = Data(fixture.utf8)
    let frames = makeFrames(id: 0x1234_5678, payload: payload)
    precondition(crc32(Data("123456789".utf8)) == 0xcbf4_3926)
    precondition(frames.allSatisfy { $0.count <= 20 } && frames.count > 3)
    precondition(frames.dropFirst().dropLast().reduce(Data()) { $0 + $1.dropFirst(7) } == payload)
    print("Mac 分包和 CRC32 自测通过。")
case []:
    setbuf(stdout, nil)
    let probe = Probe()
    DispatchQueue.main.asyncAfter(deadline: .now() + 35) { probe.expire() }
    dispatchMain()
default:
    fputs("Usage: dualkey-ble-probe [--self-test]\n", stderr)
    exit(2)
}
