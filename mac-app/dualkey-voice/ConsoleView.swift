import AppKit
import SwiftUI

final class ConsoleRoute: ObservableObject {
    enum SettingsTab: String, CaseIterable {
        case keys = "设备", lights = "状态灯", general = "通用"
    }
    @Published var settingsOpen = false
    @Published var settingsTab = SettingsTab.keys
    @Published var bindingKey = BoardKey.key2
    @Published var bindingPosition: BoardPosition?
    @Published var selectedLamp = BoardLamp.mode
    @Published var modeLightRole: LightRole?
    @Published var statusLightRole = LightRole.connected
}

struct ConsoleView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var route: ConsoleRoute
    let compact: Bool
    let showWorkspace: () -> Void
    let chooseFile: (WritableKeyPath<VoiceSettings, String>) -> Void
    let quit: () -> Void

    @Environment(\.colorScheme) private var appearance

    private var settingsOpen: Bool { route.settingsOpen }
    private var accent: Color { Color(nsColor: BrandMark.blue) }
    private var ink: Color { appearance == .dark ? Color(red: 0.65, green: 0.78, blue: 1) : accent }
    private var card: Color { Color.primary.opacity(appearance == .dark ? 0.075 : 0.045) }
    private var engineName: String {
        switch model.settings.engine {
        case .appleLocal: "Apple 本机"
        case .appleNetwork: "Apple 联网测试"
        case .whisper: "Whisper 本机"
        case .openAI: "OpenAI · " + model.dictationMode.title
        }
    }

    private var mode: String {
        switch model.state?.mode {
        case 1: "按住说"
        case 2: "点按录音"
        case 3:
            switch model.state?.preferredMode {
            case 1: "配置档 · 按住说"
            case 2: "配置档 · 点按录音"
            default: "配置档"
            }
        case 4: "保留档"
        case 5: "S3 · \(model.encodingName)"
        default: "DualKey"
        }
    }

    private var isS3: Bool { model.state?.isESPKeyboard == true }
    private var activeTab: ConsoleRoute.SettingsTab {
        isS3 && route.settingsTab == .lights ? .keys : route.settingsTab
    }
    private var connected: Bool { model.state?.authorized == true }
    private var usb: Bool { model.state?.usb == true }
    private var pairing: Bool { model.state?.pairing == true && !connected }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 16).padding(.vertical, 11)
            Divider()
            if settingsOpen {
                settingsPage
            } else {
                dictationPage
            }
            Divider()
            footer
                .padding(.horizontal, 16).padding(.vertical, 8)
        }
        .background {
            if !compact { Color(nsColor: .windowBackgroundColor) }
        }
        .tint(accent)
    }

    private var header: some View {
        HStack(spacing: 9) {
            if settingsOpen {
                iconButton("返回听写", symbol: "chevron.left") { route.settingsOpen = false }
            } else {
                Image(nsImage: BrandMark.image(size: 36))
                    .frame(width: 36, height: 36)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(settingsOpen ? "设置" : "DualKey Voice")
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(settingsOpen ? (isS3 ? "ESP-KeyBoard S3" : "DualKey Voice") : "听写工作台")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            if settingsOpen {
                Button("完成") { route.settingsOpen = false }
                    .buttonStyle(.bordered).controlSize(.small)
            } else {
                iconButton("设置", symbol: "gearshape") { route.settingsOpen = true }
            }
        }
        .frame(minHeight: 36)
    }

    private var connectionCard: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(nsImage: BrandMark.image(size: 32))
                .opacity(connected || pairing ? 1 : 0.58)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(connected ? "\(mode) · USB \(usb ? "就绪" : "离线")" : pairing ? (isS3 ? "ESP-KeyBoard · 可配对" : "DualKey · 可配对") : (isS3 ? "已发现 ESP-KeyBoard" : "键盘未连接"))
                    .font(.subheadline.weight(.semibold))
                Text(model.link)
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !isS3, let lights = model.lights {
                HStack(spacing: 5) {
                    LampDot(color: lights.mode.color)
                    LampDot(color: lights.status.color)
                }
                .accessibilityLabel("模式灯：\(lights.mode.label)；状态灯：\(lights.status.label)")
                .help("模式灯：\(lights.mode.label)；状态灯：\(lights.status.label)")
            }
            if pairing {
                Button("配对此设备", action: model.radio.pair)
                    .buttonStyle(.borderedProminent).controlSize(.small)
            } else if !connected {
                if model.state == nil {
                    Button("搜索其他键盘", action: model.radio.findOtherKeyboard)
                        .controlSize(.small).disabled(model.isWorking)
                }
                iconButton("重新连接键盘", symbol: "arrow.clockwise", action: model.radio.reconnect)
            }
        }
        .padding(10)
        .background(card, in: RoundedRectangle(cornerRadius: 12))
    }

    private var dictationPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            connectionCard
            previewEditor
            HStack(spacing: 8) {
                Button(action: model.recordFromUI) {
                    Label(model.recording ? "停止录音" : (model.settings.engine == .openAI && model.dictationMode == .type ? "录音并打字" : "录音"), systemImage: model.recording ? "stop.fill" : "mic.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(model.recording ? .red : accent)
                .disabled(!model.recording && (model.recognizing || model.sending != nil))
                if model.isWorking {
                    Button("取消", action: model.cancel).buttonStyle(.bordered)
                }
                Spacer(minLength: 4)
                Button(action: model.sendPreview) {
                    Label("打字 · 不回车", systemImage: "paperplane")
                }
                .buttonStyle(.bordered)
                .disabled(!model.canSendPreview)
                .help("通过 USB 键盘把预览文字打到目标应用。")
            }
            .controlSize(.large)
            if model.settings.engine.previewOnly {
                HStack(alignment: .center, spacing: 8) {
                    Label("联网测试仅保留预览", systemImage: "network")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("用真人样本测试", action: model.testAppleSample)
                        .buttonStyle(.bordered).controlSize(.small).disabled(model.isWorking)
                }
            }
            activity
        }
        .padding(16)
        .frame(maxHeight: .infinity)
    }

    private var previewEditor: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text("听写预览").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if !model.preview.isEmpty {
                    Text("\(model.preview.count) 字符")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text(engineName)
                    .font(.caption2.weight(.medium)).foregroundStyle(ink)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(ink.opacity(0.10), in: Capsule())
            }
            TextEditor(text: $model.preview)
                .disabled(model.usingPhrases)
                .font(.system(size: 15))
                .scrollContentBackground(.hidden)
                .padding(7)
                .frame(minHeight: compact ? 76 : 108, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.76), in: RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .topLeading) {
                    if model.preview.isEmpty {
                        Text(model.settings.engine == .openAI && model.dictationMode != .whole ? "停顿后，识别结果会逐句显示。" : "录音结束后，文字会出现在这里。\n可以先修改，再发送。")
                            .font(.callout).foregroundStyle(.secondary)
                            .padding(.top, 13).padding(.horizontal, 13)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary).allowsHitTesting(false) }
                .accessibilityLabel("听写预览")
            if !model.preview.isEmpty {
                let marks = SpeechPunctuation.counts(in: model.preview)
                Text("逗号 \(marks.comma) · 句号 \(marks.period) · 问号 \(marks.question)")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .help("预览中已有的标点。输出不会过滤这些字符。")
            }
        }
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 7) {
                if model.recognizing {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                } else {
                    Image(systemName: model.recording ? "record.circle.fill" : model.sending != nil ? "keyboard" : "info.circle")
                        .foregroundStyle(model.recording ? Color.red : Color.secondary)
                        .accessibilityHidden(true)
                }
                Text(model.notice).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
            if model.sending != nil, let s = model.state, s.total > 0, s.progress <= s.total {
                ProgressView(value: Double(s.progress), total: Double(s.total)).accessibilityLabel("打字进度")
            }
        }
    }

    private var settingsPage: some View {
        VStack(spacing: 0) {
            Picker("设置页面", selection: Binding(get: { activeTab }, set: { route.settingsTab = $0 })) {
                Text(isS3 ? "S3 键盘" : "设备").tag(ConsoleRoute.SettingsTab.keys)
                if !isS3 { Text("状态灯").tag(ConsoleRoute.SettingsTab.lights) }
                Text("通用").tag(ConsoleRoute.SettingsTab.general)
            }
            .labelsHidden().pickerStyle(.segmented)
            .padding(.horizontal, 16).padding(.vertical, 8)
            if isS3 && activeTab == .keys {
                ScrollView {
                    VStack(spacing: 12) {
                        section("快捷键", symbol: "command") {
                            if model.state?.s3SwitchCount != nil {
                                LabeledContent("按住说话", value: "右 Alt")
                                Text(model.settings.engine.previewOnly ? "Apple 联网测试仅预览，松开后需手动发送。" : "按住约 0.3 秒，等录音开始后说话。松开自动输入，不回车。")
                                    .font(.caption).foregroundStyle(.secondary)
                                Divider()
                                LabeledContent("切换编码", value: "Fn + U")
                                Text("仅 ASCII ↔ 全部码位。中英混合或 macOS 模式下，首次按下切到 ASCII。")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text(connected ? "当前固件仅支持在听写页手动发送，升级 S3 固件可启用快捷键。" : "连接后显示可用的录音和编码快捷键。")
                            }
                            Divider()
                            LabeledContent("配对 · 按住 2 秒", value: "Fn + 左 Shift + 右 Shift")
                        }
                        usbSettings
                        Text("使用 Fn + F1 进入 USB 模式。输入时按任意实体键可中止。")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(.horizontal, 16).padding(.bottom, 12)
                }
            } else {
                switch activeTab {
                case .general: generalSettings
                case .keys:
                    ScrollView {
                        KeyBindingsView(model: model, route: route, ink: ink)
                            .padding(.horizontal, 16).padding(.top, 3).padding(.bottom, 12)
                    }
                case .lights:
                    ScrollView {
                        StatusLightsView(model: model, route: route, ink: ink)
                            .padding(.horizontal, 16).padding(.top, 3).padding(.bottom, 12)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var usbSettings: some View {
        section("USB 打字", symbol: "keyboard") {
            Picker("输入编码", selection: $model.strategy) {
                Text("仅 ASCII").tag(UInt8(0))
                Text("中英混合（Ctrl+Shift+U）").tag(UInt8(1))
                Text("全部使用 Unicode 码位").tag(UInt8(2))
                if isS3 { Text("macOS · Unicode 十六进制输入").tag(UInt8(3)) }
            }
            if isS3 && model.strategy == 3 {
                Text(model.state?.supportsMacHex == true ? "先在目标 Mac 切到 Unicode Hex Input。首次使用：系统设置 → 键盘 → 输入法 → 编辑 → ＋，搜索 Unicode。" : "请先升级 S3 固件，当前版本无法发送 macOS 编码。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Picker("按键速度", selection: $model.typingPace) {
                ForEach(TypingPace.allCases, id: \.self) { pace in Text(pace.label).tag(pace) }
            }
            if model.typingPace == .automatic, model.state?.authorized == true {
                Text(model.radio.supportsFastUnicode ? "当前使用中文快档。若目标漏字，可改用 5 ms 或兼容档。"
                                                    : "当前固件使用 5 ms。升级固件后可使用中文快档。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Toggle("多段听写之间加空格", isOn: $model.gap)
        }
    }

    private var openAISettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("输出方式", selection: $model.dictationMode) {
                ForEach(DictationMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).disabled(model.isWorking)
            if model.dictationMode != .whole {
                Text(model.dictationMode == .preview
                     ? "停顿约 0.6 秒后识别，逐句显示在 Mac 上，不自动打字。"
                     : "从 App 或实体键启动都会逐句打到 USB 电脑的光标处，不回车。请保持目标窗口聚焦，取消不会撤回已打出的字。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if model.dictationMode == .type && model.state?.authorized == true && !model.partSupport {
                    Text("旧固件请用 App 的「录音并打字」。实体键启动时只逐句预览，停录后整段打字。")
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("录音会按所选方式分段或整段上传至 OpenAI，按 API 用量计费。重启后恢复本机引擎。")
                .font(.caption).foregroundStyle(.secondary)
            SecureField("OpenAI API Key", text: $model.settings.openAIKey)
                .disabled(model.isWorking)
                .onChange(of: model.settings.openAIKey) { _, _ in model.keyNotice = "" }
            HStack {
                Button("保存到钥匙串") {
                    do {
                        try TranscriptionKey.save(model.settings.openAIKey)
                        model.keyNotice = "已保存，下次选择 OpenAI 时自动读取。"
                    } catch { model.keyNotice = error.localizedDescription }
                }
                .disabled(model.settings.openAIKey.isEmpty)
                Button("移除密钥") {
                    do {
                        try TranscriptionKey.remove()
                        model.settings.openAIKey = ""
                    } catch { model.keyNotice = error.localizedDescription }
                }
            }
            .disabled(model.isWorking)
            if !model.keyNotice.isEmpty { Text(model.keyNotice).font(.caption) }
            HStack {
                if model.testingConnection {
                    ProgressView().controlSize(.small)
                    Text("正在测试转写…")
                    Button("取消测试", action: model.cancel)
                } else {
                    Button("测试连接", action: model.testConnection)
                        .disabled(!model.canTestConnection)
                    Text("上传约 5 秒的内置普通话样本，按 API 用量计费。")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !model.connectionNotice.isEmpty {
                Text(model.connectionNotice).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Divider()
            VStack(alignment: .leading, spacing: 7) {
                Toggle("随录音发送行业术语", isOn: $model.settings.sendOpenAIKeywords)
                TextField("例如 Chisel、AXI4-Lite、时序收敛", text: $model.settings.openAIVocabulary, axis: .vertical)
                    .lineLimit(2...5)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("OpenAI 专用词表")
                HStack {
                    Button("添加 RTL / EDA 术语") {
                        let terms = SpeechHints.phrases(custom: model.settings.openAIVocabulary, includeRTLEDA: true)
                        model.settings.openAIVocabulary = terms.joined(separator: "，")
                    }
                    Text("将发送 \(model.settings.openAIKeywords.count) 个词")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("用逗号或换行分隔。词表保存在本机，开启后每次听写都会发送给 OpenAI。测试连接不带词表。切换引擎后需重新开启。")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(model.isWorking)
        }
    }

    private var generalSettings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                section("语音识别", symbol: "waveform") {
                    Picker("引擎", selection: Binding(get: { model.settings.engine }, set: model.selectEngine)) {
                        Text("Apple 本机").tag(VoiceSettings.Engine.appleLocal)
                        Text("Apple 联网测试").tag(VoiceSettings.Engine.appleNetwork)
                        Text("OpenAI 在线 · gpt-transcribe").tag(VoiceSettings.Engine.openAI)
                        Text("Whisper 本机").tag(VoiceSettings.Engine.whisper)
                    }
                    .disabled(model.recording || model.recognizing)
                    Picker("语言", selection: $model.settings.language) {
                        ForEach(VoiceSettings.Language.allCases, id: \.self) { language in
                            Text(language.label(for: model.settings.engine)).tag(language)
                        }
                    }
                    .disabled(model.recording || model.recognizing)
                    if model.settings.engine != .openAI {
                        Toggle("自动标点", isOn: $model.settings.automaticPunctuation)
                        .disabled(model.recording || model.recognizing)
                            .help("要求识别引擎生成标点，结果因录音而异。")
                    }
                    if model.settings.engine.usesApple && model.settings.language == .chinese {
                        Toggle("缺标点时按停顿补逗号和句号", isOn: $model.settings.supplementChinesePunctuation)
                            .disabled(!model.settings.automaticPunctuation || model.recording || model.recognizing)
                            .help("仅用于 Apple 中文。逗号需要识别返回停顿时间；测试引擎原始准确率时可关闭。")
                    }
                    if model.settings.engine == .whisper {
                        Text("中文模式按简体中文转写，可混说英文术语；整段只说英文时选「纯英文」。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if model.settings.engine == .openAI {
                        openAISettings
                    } else if model.settings.engine.previewOnly {
                        Text("录音可能由 Apple 服务器处理。联网测试不使用词表；实体键只生成预览，退出 App 后恢复离线引擎。")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Toggle("RTL / EDA 专业词表", isOn: $model.settings.rtlEDAHints)
                        TextField("自定义词汇（逗号分隔）", text: $model.settings.vocabulary)
                            .accessibilityLabel("自定义词汇，逗号分隔")
                    }
                    if model.settings.engine == .whisper {
                        HStack {
                            TextField("whisper-cli 路径", text: $model.settings.executable)
                            Button("选择工具") { chooseFile(\.executable) }
                        }
                        HStack {
                            TextField("多语言模型路径", text: $model.settings.model)
                            Button("选择模型") { chooseFile(\.model) }
                        }
                        HStack(spacing: 8) {
                            ForEach([("Turbo · 准确率优先", VoiceSettings.accurateModel),
                                     ("Base · 速度优先", VoiceSettings.fastModel)], id: \.1) { label, file in
                                let path = VoiceSettings.modelPath(file)
                                Button(label) { model.settings.model = path }
                                    .disabled(!FileManager.default.isReadableFile(atPath: path) || model.settings.model == path)
                            }
                        }
                    }
                }
                if !isS3 { usbSettings }
                section("连接", symbol: "link") {
                    Button("搜索其他键盘", action: model.radio.findOtherKeyboard)
                        .buttonStyle(.bordered).disabled(model.isWorking)
                    Button("重新连接已配对键盘", action: model.radio.reconnect)
                        .buttonStyle(.bordered).disabled(model.isWorking)
                    Text("重新连接会保留配对记录。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16).padding(.top, 3).padding(.bottom, 12)
        }
        .frame(maxHeight: .infinity)
    }

    private func section<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(card, in: RoundedRectangle(cornerRadius: 11))
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if settingsOpen {
                Text(isS3 ? "ESP-KeyBoard S3 · \(model.encodingName)" : settingsFootnote)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !isS3 {
                    if route.settingsTab == .lights && model.lights != nil {
                        Button("撤销", action: model.discardLightEdits)
                            .buttonStyle(.borderless).controlSize(.small)
                            .disabled(model.savingDevice || model.paletteDraft == nil)
                        Button("保存配色", action: model.saveLights)
                            .buttonStyle(.borderedProminent).controlSize(.small)
                            .disabled(!model.canConfigureDevice || model.paletteDraft == nil)
                            .help("保存到 DualKey")
                    } else if route.settingsTab == .keys && model.bindings != nil {
                        if model.bindingsDraft != nil {
                            Button("撤销", action: model.discardBindingEdits)
                                .buttonStyle(.borderless).controlSize(.small)
                                .disabled(model.savingDevice)
                            Button("保存到 DualKey", action: model.saveBindings)
                                .buttonStyle(.borderedProminent).controlSize(.small)
                                .disabled(!model.canConfigureDevice || model.bindingsDraft?.canSave != true)
                        }
                    } else if model.bindingsDraft != nil {
                        Button("查看配置草稿") { route.settingsTab = .keys }
                            .buttonStyle(.borderless).controlSize(.small)
                    } else if model.paletteDraft != nil {
                        Button("查看配色草稿") { route.settingsTab = .lights }
                            .buttonStyle(.borderless).controlSize(.small)
                    }
                }
            } else {
                if compact {
                    Button(action: showWorkspace) {
                        Label("展开工作台", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .buttonStyle(.borderless).font(.caption)
                }
                Spacer(minLength: 4)
                iconButton("退出 DualKey Voice", symbol: "power", action: quit)
                    .disabled(model.isWorking || model.savingDevice)
                    .help(model.isWorking || model.savingDevice ? "请先结束当前操作" : "退出 DualKey Voice")
            }
        }
        .frame(minHeight: 24)
    }

    private var settingsFootnote: String {
        switch route.settingsTab {
        case .keys:
            if !model.deviceNotice.isEmpty { model.deviceNotice }
            else if model.bindingsDraft != nil { model.canConfigureDevice ? "动作与颜色一起保存" : "设备空闲时可保存" }
            else if model.bindings != nil { "每个拨档有独立的按键配置" }
            else { connected ? "当前为旧版配置" : "等待 DualKey 连接" }
        case .lights:
            if !model.deviceNotice.isEmpty { model.deviceNotice }
            else if model.paletteDraft != nil { model.canConfigureDevice ? "预览中 · 等待保存" : "设备空闲时可保存" }
            else { model.lights == nil ? "等待读取板上配色" : "保存后更新实物灯色" }
        case .general: "通用设置自动保存"
        }
    }

    private func iconButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title).help(title)
    }
}
