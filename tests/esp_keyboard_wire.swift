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
        bytes[1] = 1
        precondition(!WireStatus(bytes)!.isESPKeyboard)
        let frames = try Wire.frames("Hello 中 ESP-KeyBoard", job: 0x80000001, strategy: 1, speed: 3)
        for (index, var frame) in frames.enumerated() {
            frame[1] = UInt8(index+1)
            print(frame.map { String(format: "%02x", $0) }.joined())
        }
    }
}
