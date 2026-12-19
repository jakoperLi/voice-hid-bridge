import SwiftUI

struct KeyBindingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var route: ConsoleRoute
    let ink: Color

    @State private var showRGB = false
    private var position: BoardPosition { route.bindingPosition ?? model.state?.position ?? .center }
    private var key: BoardKey { route.bindingKey }
    private var saved: DeviceBindings { model.bindings ?? .defaults }
    private var editable: Bool { model.bindings != nil && model.state?.authorized == true && !model.savingDevice }
    private var entry: DeviceBindings.Entry { model.displayedBindings[position, key] }
    private var action: BindingAction { model.displayedBindings.action(position, key, state: model.state) }
    private var connected: Bool { model.state?.authorized == true }
    private let presets: [(String, LightColor)] = [
        ("熄灭", .init(0,0,0)), ("红色", .init(26,0,0)), ("橙色", .init(24,12,0)),
        ("绿色", .init(0,22,0)), ("青蓝", .init(0,12,26)), ("蓝色", .init(0,0,16)),
        ("紫色", .init(13,0,20)), ("白色", .init(16,16,16))
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            Picker("要设置的拨档", selection: Binding(get: { position }, set: { route.bindingPosition = $0 })) {
                ForEach(BoardPosition.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).frame(maxWidth: .infinity)
            board
            editor
            outputOptions
            DisclosureGroup("蓝牙配对方式") {
                hint(model.bindings != nil
                     ? "拨到左档，同时按住两个键至少两秒，再松手。"
                     : "拨到左档，按住 Key2 至少两秒，再松手。")
                    .padding(.top, 6)
            }.modifier(BindingCard())
        }
    }

    private var outputOptions: some View {
        let previewOnly = model.settings.engine.previewOnly
        return VStack(alignment: .leading, spacing: 8) {
            Label("听写输出", systemImage: "keyboard")
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Picker("用实体键停录后", selection: Binding(get: { !previewOnly && model.direct }, set: { model.direct = $0 })) {
                Text("先在 Mac 预览").tag(false)
                Text("直接打字").tag(true)
            }
            .disabled(previewOnly)
            hint(previewOnly
                 ? "Apple 联网测试只在 Mac 显示预览。"
                 : model.direct
                 ? "识别完成后，打到 DualKey USB 所连接电脑的光标处。"
                 : "文字留在 Mac，可先修改，再点「打字 · 不回车」。")
            Divider()
            Toggle("允许用录音键发回车", isOn: Binding(get: { !previewOnly && model.commit }, set: { model.commit = $0 }))
                .disabled(previewOnly || model.isWorking || (model.state?.authorized == true && model.state?.stage != 0))
            if !previewOnly { hint(enterHint) }
        }.modifier(BindingCard())
    }

    private var enterHint: String {
        guard model.commit else { return "关闭时，录音键不会发回车。建议测试时保持关闭。" }
        switch model.state.flatMap({ DeviceVoiceMode(rawValue: $0.preferredMode) }) {
        case .hold: return "文字打完后，短按录音键发一次回车。松手停录时不发回车。"
        case .toggle: return "长按录音键再松手可发回车；如果还在录音，会先停录并打字。"
        case nil: return "普通停录不发回车。连接 DualKey 后会显示当前的回车手势。"
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(nsImage: BrandMark.image(size: 30)).frame(width: 30, height: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("DualKey C147").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if let physical = model.state?.position, connected {
                    Text("当前\(physical.label) · USB \(model.state?.usb == true ? "就绪" : "离线")")
                        .font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text("未连接").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            if model.state?.pairing == true && !connected {
                Button("配对", action: model.radio.pair).buttonStyle(.borderedProminent).controlSize(.small)
            } else if !connected {
                Button("重连", action: model.radio.reconnect).controlSize(.small).disabled(model.isWorking)
            } else if route.bindingPosition != nil {
                Button("跟随拨档") { route.bindingPosition = nil }
                    .buttonStyle(.borderless).font(.caption).foregroundStyle(ink)
            }
        }
    }

    private var board: some View {
        VStack(spacing: 4) {
            DualKeyOutline { ForEach(BoardKey.allCases, id: \.self, content: keycap) }
            Text(boardCaption)
                .font(.caption2).foregroundStyle(.secondary).padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 9).padding(.vertical, 7)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }
    private var boardCaption: String {
        if !connected { return "设备未连接 · 显示默认布局" }
        if model.bindingsUnavailable { return "点键帽查看 · 当前为旧版布局" }
        if model.bindings == nil { return "正在读取 · 暂显示默认布局" }
        return model.bindingsDraft == nil ? "点键帽编辑 · 图中显示已保存的配置" : "图中仍显示已保存的配置"
    }

    private func keycap(_ boardKey: BoardKey) -> some View {
        let assigned = saved.action(position, boardKey, state: model.state)
        let label = assigned == .shortcut ? saved[position, boardKey].shortcut.label : assigned.label
        let empty = assigned == .unassigned
        let illumination = saved[position, boardKey].color ?? assigned.defaultColor(palette: model.lights?.palette ?? .defaults, state: model.state)
        let tint = !empty && illumination?.isOff == false ? illumination.map(displayColor) : nil
        let selected = boardKey == key
        let shape = RoundedRectangle(cornerRadius: 9)
        return Button { route.bindingKey = boardKey } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: assigned.symbol).font(.system(size: 10, weight: .semibold))
                    Text(boardKey.label).font(.system(size: 9, weight: .medium, design: .monospaced))
                    Spacer(minLength: 0)
                    Capsule().fill(tint ?? .white.opacity(0.18)).frame(width: 16, height: 3)
                        .shadow(color: tint?.opacity(0.85) ?? .clear, radius: 3)
                }.foregroundStyle(.white.opacity(0.72))
                Text(label).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(empty ? 0.53 : 0.98))
                    .lineLimit(1).minimumScaleFactor(0.84)
            }
            .padding(8).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(tint?.opacity(0.19) ?? .white.opacity(0.065), in: shape)
            .overlay { shape.strokeBorder(selected ? .white.opacity(0.85) : .white.opacity(0.17), lineWidth: selected ? 1.4 : 1) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(position.label) \(boardKey.label)：\(label)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("\(position.label) · \(key.label)").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if let baseline = model.bindings, entry != baseline[position, key] {
                    Text("未保存").font(.caption2.weight(.medium)).foregroundStyle(ink)
                }
            }
            if editable {
                Picker("动作", selection: Binding(get: { entry.action }, set: { value in
                    var next = entry; next.action = value
                    if value == .unassigned { next.color = nil }
                    if value != .shortcut { next.shortcut = KeyShortcut() }
                    edit(next)
                })) {
                    ForEach(BindingAction.allCases.filter { $0 != .shortcut || model.radio.supportsShortcuts }, id: \.self) { option in
                        Text(option == .factory ? "默认 · \(DeviceBindings.defaults.action(position, key, state: model.state).label)" : option.label)
                            .tag(option)
                    }
                }
                if !action.guidance.isEmpty { hint(action.guidance) }
                if action == .shortcut { shortcutEditor }
                else if !model.radio.supportsShortcuts { hint("自定义快捷键需要固件 2.09。") }
                voiceModePicker
                if action != .unassigned { colorEditor }
                else { hint("未分配的键在图中显示灰色。") }
            } else if connected && model.bindingsUnavailable {
                Text(action.label).font(.caption.weight(.semibold))
                if !action.guidance.isEmpty { hint(action.guidance) }
                voiceModePicker
                if position == .center && key == .key1, let old = model.state?.key1Action {
                    Picker("退格方式", selection: Binding(get: { old }, set: model.changeKey1)) {
                        ForEach(DeviceKey1.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.disabled(!model.canConfigureDevice)
                }
                hint("为任意档位的每个键分配动作和颜色，需要固件 2.06。")
            } else {
                Text(action.label).font(.caption.weight(.semibold))
                hint(!connected ? model.link : model.savingDevice ? "正在保存…" : "正在读取设备上的按键配置…")
            }
        }.modifier(BindingCard())
    }

    private var shortcutEditor: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                ForEach(KeyShortcut.Modifier.allCases, id: \.self) { modifier in
                    Toggle(modifier.label, isOn: Binding(get: { entry.shortcut.modifiers & modifier.rawValue != 0 }, set: { enabled in
                        var next = entry
                        if enabled { next.shortcut.modifiers |= modifier.rawValue }
                        else { next.shortcut.modifiers &= ~modifier.rawValue }
                        edit(next)
                    })).toggleStyle(.checkbox)
                }
            }
            Picker("发送的键", selection: Binding(get: { entry.shortcut.usage }, set: { usage in
                var next = entry
                next.shortcut.usage = usage
                edit(next)
            })) {
                Text("请选择").tag(UInt8(0))
                ForEach(KeyShortcut.keys, id: \.usage) { key in Text(key.label).tag(key.usage) }
            }
        }.controlSize(.small)
    }

    @ViewBuilder private var voiceModePicker: some View {
        if action == .voice, let mode = model.state.flatMap({ DeviceVoiceMode(rawValue: $0.preferredMode) }) {
            Picker("录音方式", selection: Binding(get: { mode }, set: model.changeDeviceMode)) {
                ForEach(DeviceVoiceMode.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .disabled(!model.canConfigureDevice)
            hint(mode.gestureHint)
        }
    }

    private var colorEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text("颜色").font(.callout.weight(.medium))
                Spacer()
                Button("默认色") { setColor(nil) }.buttonStyle(.borderless).font(.caption)
                    .disabled(entry.color == nil)
            }
            HStack(spacing: 6) {
                ForEach(presets, id: \.0) { name, color in
                    Button { setColor(color) } label: {
                        LampDot(color: color, diameter: 17).frame(width: 23, height: 23)
                            .overlay { Circle().strokeBorder(entry.color == color ? ink : .clear, lineWidth: 1.5) }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(name).help(name)
                }
                Spacer(minLength: 0)
                LampDot(color: shownColor, diameter: 14)
            }
            DisclosureGroup("自定颜色", isExpanded: $showRGB) {
                ForEach(0..<3) { channel in
                    let caption = ["红", "绿", "蓝"][channel]
                    HStack(spacing: 8) {
                        Text(caption).font(.caption)
                        Slider(value: Binding(get: { Double(channelValues[channel]) }, set: { value in
                            var rgb = channelValues; rgb[channel] = Int(value)
                            setColor(LightColor(rgb[0],rgb[1],rgb[2]))
                        }), in: 0...31, step: 1).accessibilityLabel(caption)
                        Text("\(channelValues[channel])").font(.caption.monospacedDigit()).frame(width: 19)
                    }
                }
            }.font(.caption)
        }
    }
    private var shownColor: LightColor? {
        entry.color ?? action.defaultColor(palette: model.lights?.palette ?? .defaults, state: model.state)
    }
    private var channelValues: [Int] {
        [shownColor?.red ?? 0, shownColor?.green ?? 0, shownColor?.blue ?? 0]
    }
    private func setColor(_ color: LightColor?) {
        var next = entry
        next.color = color
        edit(next)
    }
    private func edit(_ next: DeviceBindings.Entry) {
        let editing = position
        if route.bindingPosition == nil { route.bindingPosition = editing }
        model.editBinding(editing, key, next)
    }
    private func displayColor(_ c: LightColor) -> Color {
        let scale = Double(max(c.red,c.green,c.blue,8))
        return Color(red: Double(c.red)/scale, green: Double(c.green)/scale, blue: Double(c.blue)/scale)
    }
    private func hint(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct BindingCard: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, alignment: .leading).padding(10)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
    }
}
