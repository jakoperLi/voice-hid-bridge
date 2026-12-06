import SwiftUI

private extension LightColor {
    var swatch: Color {
        let peak = Double(max(red, green, blue, 8))
        return Color(red: Double(red)/peak, green: Double(green)/peak, blue: Double(blue)/peak)
    }
}

struct LampDot: View {
    let color: LightColor?
    var diameter: CGFloat = 9
    var body: some View {
        Circle().fill(color.map { $0.isOff ? Color.secondary.opacity(0.12) : $0.swatch } ?? Color.secondary.opacity(0.12))
            .overlay { Circle().strokeBorder(.primary.opacity(0.12), lineWidth: 1) }
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
    }
}

// USB-C faces up. Pixel 0 is by the lanyard hole.
enum BoardLamp: CaseIterable {
    case mode, status

    var label: String { self == .mode ? "模式灯" : "状态灯" }
    var roles: [LightRole] {
        switch self {
        case .mode: [.hold, .toggle, .usbOffline]
        case .status: [.connected, .pairing, .recording, .processing, .ready, .error]
        }
    }
}

struct DualKeyOutline<Contents: View>: View {
    let contents: Contents
    init(@ViewBuilder contents: () -> Contents) { self.contents = contents() }

    var body: some View {
        VStack(spacing: 4) {
            VStack(spacing: 2) {
                Text("USB‑C").font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
                Capsule().fill(.secondary.opacity(0.55)).frame(width: 20, height: 5)
            }
            .padding(.bottom, -6)
            .accessibilityElement(children: .ignore).accessibilityLabel("USB‑C 接口朝上")
            HStack(spacing: 7) {
                Capsule().strokeBorder(.white.opacity(0.26))
                    .background(.black.opacity(0.60), in: Capsule())
                    .frame(width: 8, height: 18).rotationEffect(.degrees(17)).padding(.horizontal, 3)
                    .accessibilityHidden(true)
                contents
            }
            .padding(8).frame(maxWidth: 330)
            .background(
                LinearGradient(colors: [Color(red: 0.22, green: 0.26, blue: 0.33), Color(red: 0.12, green: 0.14, blue: 0.20)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 15)
            )
        }
    }
}

struct StatusLightsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var route: ConsoleRoute
    let ink: Color
    @State private var showRGB = false

    private var connected: Bool { model.state?.authorized == true }
    private var pairing: Bool { model.state?.pairing == true && !connected }
    private var activeLamp: BoardLamp { route.selectedLamp }
    private var activeRole: LightRole { role(for: activeLamp) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            deviceHeader
            board
            lightsSection
            if model.bindings != nil {
                hint("各档键帽的待机配色在「设备」里设置。")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var deviceHeader: some View {
        HStack(spacing: 7) {
            Image(nsImage: BrandMark.image(size: 30)).frame(width: 30, height: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("DualKey C147").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("点图上的灯来设置").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            if connected {
                Label("已连接", systemImage: "checkmark.circle.fill").font(.caption2.weight(.medium))
                    .foregroundStyle(ink).padding(.horizontal, 7).padding(.vertical, 4)
                    .background(Color.primary.opacity(0.055), in: Capsule())
            } else if pairing {
                Button("配对", action: model.radio.pair).buttonStyle(.borderedProminent).controlSize(.small)
            } else {
                Button("重连", action: model.radio.reconnect).controlSize(.small).disabled(model.isWorking)
            }
        }
    }

    private var board: some View {
        VStack(spacing: 6) {
            DualKeyOutline { ForEach(BoardLamp.allCases, id: \.self, content: lampButton) }
            Text("情景配色预览").font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 9).padding(.vertical, 7)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }

    private func lampButton(_ lamp: BoardLamp) -> some View {
        let scenario = role(for: lamp)
        let color = model.lights == nil ? nil : model.displayedPalette[scenario]
        let glow = color.flatMap { $0.isOff ? nil : $0.swatch }
        let selected = activeLamp == lamp
        let outline = Color(red: 0.65, green: 0.79, blue: 1)
        let shape = RoundedRectangle(cornerRadius: 9)
        let behavior = color.map { $0.isOff ? "熄灭" : scenario.flashes ? "闪烁" : "常亮" }
        let caption = color == nil ? "未同步" : scenario.label

        return Button {
            if !selected { route.selectedLamp = lamp }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(lamp.label).font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 4)
                    Capsule().fill(glow ?? .white.opacity(0.22)).frame(width: 22, height: 4)
                        .shadow(color: glow?.opacity(0.9) ?? .clear, radius: 4)
                }
                Text(behavior.map { "\(caption) · \($0)" } ?? caption).font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.76)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white).padding(8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(glow?.opacity(0.19) ?? .white.opacity(0.07), in: shape)
            .overlay { shape.strokeBorder(selected ? outline : .white.opacity(0.18), lineWidth: selected ? 1.5 : 1) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(lamp == .mode ? "左侧模式灯" : "右侧状态灯")
        .accessibilityValue([caption, behavior].compactMap { $0 }.joined(separator: "，"))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .help("设置\(lamp.label)的配色")
    }

    private func role(for lamp: BoardLamp) -> LightRole {
        switch lamp {
        case .mode: route.modeLightRole ?? (model.state?.preferredMode == 2 ? .toggle : .hold)
        case .status: route.statusLightRole
        }
    }

    private var roleSelection: Binding<LightRole> {
        if activeLamp == .status { return $route.statusLightRole }
        return Binding(get: { role(for: .mode) }, set: { route.modeLightRole = $0 })
    }

    private var lightsSection: some View {
        card {
            if model.lights != nil {
                HStack(spacing: 8) {
                    heading(activeLamp.label)
                    Spacer(minLength: 4)
                    Picker("灯光情景", selection: roleSelection) {
                        ForEach(activeLamp.roles, id: \.self) { Text($0.label).tag($0) }
                    }.labelsHidden().fixedSize().controlSize(.small)
                }
                colorEditor(activeRole).disabled(model.savingDevice)
                if !model.lightsMessage.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        hint(model.lightsMessage)
                        Spacer(minLength: 0)
                        Button("重读", action: model.radio.retryLights).controlSize(.small)
                    }
                }
            } else {
                heading(activeLamp.label)
                hint(!connected ? "连接 DualKey 后可以读取和修改灯色。" : model.state?.key1Action == nil ?
                     "需要固件 2.03 或更新版本。" : model.lightsMessage.isEmpty ? "正在读取灯色…" : model.lightsMessage)
                if connected && model.state?.key1Action != nil {
                    Button("重新读取", action: model.radio.retryLights).controlSize(.small)
                } else if !connected { hint(model.link) }
            }
        }
    }

    private func colorEditor(_ role: LightRole) -> some View {
        let color = model.displayedPalette[role]
        let swatches: [(String, LightColor)] = [
            ("熄灭", .init(0,0,0)), ("红色", .init(26,0,0)), ("橙色", .init(24,12,0)), ("绿色", .init(0,22,0)),
            ("青蓝", .init(0,12,26)), ("蓝色", .init(0,0,16)), ("紫色", .init(13,0,20)), ("白色", .init(16,16,16))
        ]
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                ForEach(swatches, id: \.0) { name, swatch in
                    let selected = swatch == color
                    Button { editColor(role, swatch) } label: {
                        LampDot(color: swatch, diameter: 18)
                            .overlay {
                                if swatch.isOff {
                                    Image(systemName: "slash.circle")
                                        .font(.system(size: 17, weight: .light)).foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 25, height: 25)
                            .overlay { Circle().strokeBorder(selected ? ink : .clear, lineWidth: 1.5) }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name).accessibilityAddTraits(selected ? [.isSelected] : []).help(name)
                }
                Spacer(minLength: 4)
                Text(color.isOff ? "熄灭" : role.flashes ? "闪烁" : "常亮")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Button(showRGB ? "收起微调" : "自定颜色") { showRGB.toggle() }
                    .buttonStyle(.borderless).foregroundStyle(ink).font(.caption)
                Spacer(minLength: 4)
                Button("恢复本灯默认色") { model.restoreDefaultLights(for: activeLamp.roles) }
                    .buttonStyle(.borderless).foregroundStyle(ink).font(.caption)
            }
            if showRGB {
                rgbSlider("红", role, \.red)
                rgbSlider("绿", role, \.green)
                rgbSlider("蓝", role, \.blue)
            }
        }
    }

    private func rgbSlider(_ name: String, _ role: LightRole, _ component: KeyPath<LightColor, Int>) -> some View {
        HStack(spacing: 8) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Slider(value: Binding(get: { Double(model.displayedPalette[role][keyPath: component]) },
                                  set: { value in
                                      let old = model.displayedPalette[role], next = Int(value)
                                      editColor(role, LightColor(component == \.red ? next : old.red,
                                                                 component == \.green ? next : old.green,
                                                                 component == \.blue ? next : old.blue))
                                  }), in: 0...31, step: 1)
                .accessibilityLabel(name)
            Text("\(model.displayedPalette[role][keyPath: component])")
                .font(.caption2.monospacedDigit()).frame(width: 19, alignment: .trailing)
        }
    }

    private func editColor(_ role: LightRole, _ color: LightColor) {
        if activeLamp == .mode && route.modeLightRole == nil { route.modeLightRole = role }
        model.editColor(role, color)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 11))
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
    }
    private func hint(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
