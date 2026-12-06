import AppKit
import Combine
import SwiftUI

final class Desktop: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let popover = NSPopover()
    private var window: NSWindow?
    private var model: AppModel?
    private var statusItem: NSStatusItem?
    private var statusObserver: AnyCancellable?
    private var filePanel: NSOpenPanel?
    private let panelRoute = ConsoleRoute()
    private let windowRoute = ConsoleRoute()
    private let panelWidth = 390.0

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = AppModel()
        self.model = model
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "DualKeyVoice"
        statusItem = item
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover)
            button.setAccessibilityLabel("DualKey Voice")
        }
        popover.behavior = .transient
        popover.delegate = self
        statusObserver = model.$recording.combineLatest(model.$recognizing, model.$sending)
            .map { recording, recognizing, sending -> BrandMark.Activity in
                recording ? .recording : recognizing ? .recognizing : sending != nil ? .typing : .idle
            }
            .removeDuplicates()
            .sink { [weak self] in self?.updateStatusItem(activity: $0) }
    }

    private func updateStatusItem(activity: BrandMark.Activity) {
        guard let button = statusItem?.button else { return }
        button.image = BrandMark.image(size: 18, monochrome: true, activity: activity)
        button.toolTip = activity.label.map { "DualKey Voice · \($0)" } ?? "DualKey Voice"
        button.setAccessibilityValue(activity.label)
    }

    private func console(for model: AppModel, compact: Bool) -> ConsoleView {
        ConsoleView(model: model, route: compact ? panelRoute : windowRoute, compact: compact,
                    showWorkspace: { [weak self] in self?.showWindow() },
                    chooseFile: { [weak self] in self?.chooseFile($0, compact: compact) },
                    quit: { NSApp.terminate(nil) })
    }

    @objc private func togglePopover() {
        if popover.isShown { popover.performClose(nil) } else { showPopover() }
    }

    private func showPopover() {
        guard !popover.isShown, filePanel == nil, let model, let button = statusItem?.button,
              button.window != nil else { return }
        let height = min(500, max(360, (button.window?.screen?.visibleFrame.height ?? 536) - 36))
        let size = NSSize(width: panelWidth, height: height)
        if popover.contentSize != size || popover.contentViewController == nil {
            popover.contentViewController = NSHostingController(rootView: console(for: model, compact: true)
                .frame(width: size.width, height: size.height))
            popover.contentSize = size
        }
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func showWindow() {
        guard let model else { return }
        popover.performClose(nil)
        if window == nil {
            let standard = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 510),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            standard.title = "DualKey Voice"
            standard.isReleasedWhenClosed = false
            standard.contentMinSize = NSSize(width: 450, height: 405)
            standard.contentView = NSHostingView(rootView: console(for: model, compact: false))
            if !standard.setFrameAutosaveName("DualKeyVoiceWorkspace") { standard.center() }
            window = standard
        }
        NSApp.activate()
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func chooseFile(_ field: WritableKeyPath<VoiceSettings, String>, compact: Bool) {
        guard filePanel == nil, let model else { return }
        let panel = NSOpenPanel()
        panel.title = field == \.executable ? "选择 Whisper 工具" : "选择多语言模型"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        let path = model.settings[keyPath: field]
        if !path.isEmpty { panel.directoryURL = URL(fileURLWithPath: path).deletingLastPathComponent() }
        filePanel = panel
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            if response == .OK, let url = self.filePanel?.url { self.model?.settings[keyPath: field] = url.path }
            self.filePanel = nil
            if compact { DispatchQueue.main.async { self.showPopover() } }
        }
        NSApp.activate()
        if compact { popover.close(); panel.begin(completionHandler: finish) }
        else if let window { panel.beginSheetModal(for: window, completionHandler: finish) }
        else { panel.begin(completionHandler: finish) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if window?.isVisible == true { window?.makeKeyAndOrderFront(nil) }
        else { showPopover() }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        model?.shutdown()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
    }
}
