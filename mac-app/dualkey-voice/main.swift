import AppKit
import Foundation

let args = Array(CommandLine.arguments.dropFirst())
do {
    if (4...5).contains(args.count) && args[0] == "--frames", let id = UInt32(args[1]), let strategy = UInt8(args[2]),
       let speed = args.count == 4 ? UInt8(0) : UInt8(args[4]) {
        precondition(Wire.crc(Data("123456789".utf8)) == 0xcbf4_3926)
        let frames = try Wire.frames(args[3], job: id, strategy: strategy, speed: speed)
        for (i, var frame) in frames.enumerated() { frame[1] = UInt8(i+1); print(frame.map { String(format:"%02x",$0) }.joined()) }
    } else if (2...5).contains(args.count) && args[0] == "--transcribe" {
        var config = VoiceSettings.defaults(); config.engine = .whisper
        if args.count > 2 { config.model = args[2] }
        if args.count > 3 {
            guard let language = VoiceSettings.Language(rawValue: args[3]) else {
                throw WireError.message("Whisper 语言仅支持 zh（中文为主）或 en（纯英文）。")
            }
            config.language = language
        }
        if args.count > 4 { config.executable = args[4] }
        print(try Speech.recognize(URL(fileURLWithPath: args[1]), settings: config))
    } else if args.isEmpty {
        let app = NSApplication.shared, delegate = Desktop()
        let menu = NSMenu(), item = NSMenuItem(); menu.addItem(item)
        let appMenu = NSMenu(); appMenu.addItem(withTitle: "退出 DualKey Voice", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = appMenu
        let windowItem = NSMenuItem(); menu.addItem(windowItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        let editItem = NSMenuItem(); menu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑"); editItem.submenu = editMenu
        for (title, action, key) in [("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            editMenu.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        app.mainMenu = menu
        app.setActivationPolicy(.accessory); app.delegate = delegate; app.run()
    } else { throw WireError.message("参数：--frames ID STRATEGY TEXT [SPEED] 或 --transcribe WAV [MODEL [LANG [WHISPER_CLI]]]") }
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8)); exit(1)
}
