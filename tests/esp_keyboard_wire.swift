import Foundation

@main
enum KeyboardFrames {
    static func main() throws {
        var bytes = Data(repeating: 0, count: 20)
        bytes[0] = 1
        bytes[1] = 5
        bytes[3] = 9
        let state = WireStatus(bytes)!
        precondition(state.isESPKeyboard && state.usb && state.authorized)
        precondition(state.position == nil && state.key1Action == nil)
        var toggle = S3EncodingSwitch()
        bytes[4] = 129
        precondition(toggle.update(WireStatus(bytes), strategy: 0) == 2)
        precondition(toggle.update(WireStatus(bytes), strategy: 2) == 2)
        bytes[4] = 130
        precondition(toggle.update(WireStatus(bytes), strategy: 2) == 0)
        bytes[4] = 131
        precondition(toggle.update(WireStatus(bytes), strategy: 1) == 0)
        bytes[4] = 255
        precondition(toggle.update(WireStatus(bytes), strategy: 0) == 0)
        bytes[4] = 128
        precondition(toggle.update(WireStatus(bytes), strategy: 0) == 2)
        bytes[1] = 1
        precondition(!WireStatus(bytes)!.isESPKeyboard)
        bytes[1] = 5; bytes[3] |= 32
        let mac = WireStatus(bytes)!
        precondition(mac.supportsMacHex && !mac.configuredEnter)
        let macFrames = try Wire.frames("A中。😀", job: 1, strategy: 3, speed: 3)
        precondition(macFrames[0][12] == 3)
        let frames = try Wire.frames("Hello 中 ESP-KeyBoard", job: 0x80000001, strategy: 1, speed: 3)
        let child = try Wire.phraseFrames("Hello 中 ESP-KeyBoard", id: 0x80000001, parent: 1, strategy: 1, speed: 3, space: false)
        precondition(child[0] == Data([22]) + frames[0].dropFirst() + Data([1,0,0,0]))
        precondition(child.dropFirst() == frames.dropFirst())
        let standalone = try Wire.phraseFrames("Hello 中 ESP-KeyBoard", id: 0x80000001, parent: nil, strategy: 1, speed: 3, space: false)
        precondition(standalone == frames)
        for (index, var frame) in frames.enumerated() {
            frame[1] = UInt8(index+1)
            print(frame.map { String(format: "%02x", $0) }.joined())
        }
    }
}
