import AppKit
import AVFoundation
import Combine
import Foundation
import Speech
import os

private let outputLog = Logger(subsystem: "local.voicehidbridge.dualkeyvoice", category: "output")

final class AppModel: ObservableObject {
    @Published var preview = ""
    @Published var link = "正在初始化蓝牙"
    @Published var notice = "点「录音」或使用键盘录音键开始。"
    @Published var state: WireStatus?
    @Published private(set) var lights: DeviceLights?
    @Published private(set) var lightsMessage = ""
    @Published private(set) var paletteDraft: LightPalette?
    @Published private(set) var bindings: DeviceBindings?
    @Published private(set) var bindingsDraft: DeviceBindings?
    @Published private(set) var bindingsUnavailable = false
    @Published private(set) var savingDevice = false
    @Published private(set) var deviceNotice = ""
    @Published var dictationMode: DictationMode = .whole {
        didSet { prefs.set(dictationMode.rawValue, forKey: "dictationMode") }
    }
    private var phrases: PhraseDictation?
    var usingPhrases: Bool { phrases != nil }
    var partSupport: Bool { radio.supportsParts }
    @Published var recording = false
    @Published var recognizing = false
    @Published var sending: UInt32?
    @Published var settings: VoiceSettings {
        didSet {
            if settings.openAIKey != oldValue.openAIKey || settings.engine != oldValue.engine {
                connectionNotice = ""
            }
            save()
        }
    }
    @Published var direct = false { didSet { save() } }
    @Published var commit = true { didSet { save() } }
    @Published var gap = true { didSet { save() } }
    @Published private var dualKeyStrategy: UInt8 = 0 { didSet { save() } }
    @Published private var s3Strategy: UInt8 = 0 { didSet { save() } }
    private var encodingSwitch = S3EncodingSwitch()
    var strategy: UInt8 {
        get { state?.isESPKeyboard == true ? s3Strategy : dualKeyStrategy }
        set {
            if state?.isESPKeyboard == true { s3Strategy = newValue }
            else { dualKeyStrategy = newValue }
        }
    }
    var encodingName: String { strategy == 0 ? "仅 ASCII" : strategy == 1 ? "中英混合" : strategy == 3 ? "macOS 十六进制" : "全部码位" }
    @Published var typingPace: TypingPace = .automatic { didSet { save() } }

    var isWorking: Bool { recording || recognizing || sending != nil }
    var canConfigureDevice: Bool {
        guard let state, state.authorized, state.key1Action != nil, state.mode != 0, state.stage == 0 else { return false }
        return !isWorking && micRequest == nil && !savingDevice
    }
    var canSendPreview: Bool {
        guard let state, state.authorized, state.usb, canType(in: state), state.stage == 0 else {
            return false
        }
        return !isWorking && micRequest == nil && !preview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private func canType(in state: WireStatus) -> Bool {
        if state.isESPKeyboard { return true }
        guard let position = state.position else { return false }
        return position == .center || BoardKey.allCases.contains {
            bindings?.action(position, $0, state: state) == .voice
        }
    }

    let radio = Radio()
    private var recorder: Recording?, micRequest: UUID?, recordingLimit: DispatchWorkItem?
    private var cancelInference: SpeechCancellation?
    private var inference: UUID?, inferenceJob: UInt32?, handledJob: UInt32?
    private var cancellationStatus: UInt32?
    private let prefs = UserDefaults.standard
    private var readyToSave = false
    private var configured: Bool?
    private var lastOutcome: UInt32?
    private var linkEpoch = UUID()

    init(startRadio: Bool = true) {
        let defaults = VoiceSettings.defaults()
        let offlineEngine: VoiceSettings.Engine = (prefs.object(forKey: "appleSpeech") as? Bool ?? true)
            ? .appleLocal : .whisper
        settings = VoiceSettings(executable: prefs.string(forKey: "whisperCLI") ?? defaults.executable,
                                 model: prefs.string(forKey: "whisperModel") ?? defaults.model,
                                 language: offlineEngine.preferredLanguage(prefs),
                                 vocabulary: prefs.string(forKey: "vocabulary") ?? defaults.vocabulary,
                                 rtlEDAHints: prefs.bool(forKey: "rtlEDAHints"),
                                 automaticPunctuation: prefs.object(forKey: "automaticPunctuation") as? Bool ?? true,
                                 supplementChinesePunctuation: prefs.bool(forKey: "supplementChinesePunctuation"),
                                 engine: offlineEngine,
                                 openAIVocabulary: prefs.string(forKey: "openAIVocabulary") ?? "")
        dictationMode = DictationMode(rawValue: prefs.integer(forKey: "dictationMode")) ?? .whole
        direct = prefs.bool(forKey: "direct")
        commit = prefs.object(forKey: "recordingKeySubmit") as? Bool ?? true
        gap = prefs.object(forKey: "gap") as? Bool ?? true
        dualKeyStrategy = UInt8(clamping: min(max(prefs.integer(forKey: "strategy"),0),2))
        s3Strategy = prefs.object(forKey: "s3Strategy") == nil ? dualKeyStrategy : UInt8(clamping: min(max(prefs.integer(forKey: "s3Strategy"),0),3))
        typingPace = TypingPace.restored(prefs)
        readyToSave = true
        radio.onMessage = { [weak self] message in
            if let self, self.link != message { self.link = message }
        }
        radio.onStatus = { [weak self] in self?.refresh($0) }
        radio.onLights = { [weak self] in self?.refreshLights($0) }
        radio.onLightsMessage = { [weak self] message in
            if let self, self.lightsMessage != message { self.lightsMessage = message }
        }
        radio.onBindings = { [weak self] in self?.refreshBindings($0) }
        radio.onBindingsUnavailable = { [weak self] value in
            if let self, self.bindingsUnavailable != value { self.bindingsUnavailable = value }
        }
        if startRadio { radio.start() }
    }
    private func save() {
        guard readyToSave else { return }
        prefs.set(settings.executable, forKey: "whisperCLI"); prefs.set(settings.model, forKey: "whisperModel")
        prefs.set(settings.language.rawValue, forKey: settings.engine.languagePreferenceKey)
        prefs.set(settings.vocabulary, forKey: "vocabulary")
        prefs.set(settings.openAIVocabulary, forKey: "openAIVocabulary")
        prefs.set(settings.rtlEDAHints, forKey: "rtlEDAHints")
        prefs.set(settings.automaticPunctuation, forKey: "automaticPunctuation")
        prefs.set(settings.supplementChinesePunctuation, forKey: "supplementChinesePunctuation")
        if !settings.engine.allowsNetwork { prefs.set(settings.engine.usesApple, forKey: "appleSpeech") }
        prefs.set(direct, forKey: "direct"); prefs.set(gap, forKey: "gap")
        prefs.set(commit, forKey: "recordingKeySubmit")
        prefs.set(Int(s3Strategy), forKey: "s3Strategy")
        prefs.set(Int(dualKeyStrategy), forKey: "strategy"); prefs.set(Int(typingPace.rawValue), forKey: "typingPace")
    }
    func shutdown() {
        phrases?.cancel(); phrases = nil
        cancelInference?.cancel(); recordingLimit?.cancel()
        recorder?.recorder.stop(); recorder = nil; radio.shutdown()
    }
    @Published var keyNotice = ""
    func selectEngine(_ engine: VoiceSettings.Engine) {
        guard settings.engine != engine else { return }
        var next = settings
        keyNotice = ""
        if engine == .openAI && next.openAIKey.isEmpty {
            do { next.openAIKey = try TranscriptionKey.load() }
            catch { keyNotice = error.localizedDescription }
        }
        next.engine = engine
        next.sendOpenAIKeywords = false
        next.language = engine.preferredLanguage(prefs)
        settings = next
    }
    func changeDeviceMode(_ mode: DeviceVoiceMode) {
        if state?.preferredMode != mode.rawValue { writeDeviceSetting([Wire.setVoiceMode(mode)]) }
    }
    func changeKey1(_ action: DeviceKey1) {
        if state?.key1Action != action { writeDeviceSetting([Wire.setKey1(action)]) }
    }
    var displayedPalette: LightPalette { paletteDraft ?? lights?.palette ?? .defaults }
    var displayedBindings: DeviceBindings { bindingsDraft ?? bindings ?? .defaults }
    func editBinding(_ position: BoardPosition, _ key: BoardKey, _ entry: DeviceBindings.Entry) {
        guard let bindings, !savingDevice else { return }
        var next = displayedBindings
        next[position, key] = entry
        let draft: DeviceBindings? = next == bindings ? nil : next
        if draft != bindingsDraft { bindingsDraft = draft }
        if !deviceNotice.isEmpty { deviceNotice = "" }
    }
    func discardBindingEdits() {
        if bindingsDraft != nil { bindingsDraft = nil }
        if !deviceNotice.isEmpty { deviceNotice = "" }
    }
    func saveBindings() {
        guard bindings != nil, let draft = bindingsDraft, draft.canSave else { return }
        writeDeviceSetting(draft.frames(supportsShortcuts: radio.supportsShortcuts), refresh: .bindings)
    }
    private func refreshBindings(_ next: DeviceBindings?) {
        if bindings != next { bindings = next }
        if bindingsDraft != nil && (next == nil || next == bindingsDraft) { bindingsDraft = nil }
    }
    func editColor(_ role: LightRole, _ color: LightColor) {
        guard let lights, !savingDevice else { return }
        var changed = displayedPalette
        changed[role] = color
        let next: LightPalette? = changed == lights.palette ? nil : changed
        if paletteDraft != next { paletteDraft = next }
        if !deviceNotice.isEmpty { deviceNotice = "" }
    }
    func restoreDefaultLights(for roles: [LightRole]) {
        guard let lights, !savingDevice else { return }
        var changed = displayedPalette
        for role in roles { changed[role] = LightPalette.defaults[role] }
        let next: LightPalette? = lights.palette == changed ? nil : changed
        if paletteDraft != next { paletteDraft = next }
        if !deviceNotice.isEmpty { deviceNotice = "" }
    }
    func discardLightEdits() {
        if paletteDraft != nil { paletteDraft = nil }
        if !deviceNotice.isEmpty { deviceNotice = "" }
    }
    func saveLights() {
        guard lights != nil, let paletteDraft else { return }
        writeDeviceSetting([paletteDraft.frame], refresh: .lights)
    }
    private func refreshLights(_ value: DeviceLights?) {
        if lights != value { lights = value }
        if let saved = value?.palette, saved == paletteDraft { paletteDraft = nil }
    }
    private enum SettingReadback { case lights, bindings }
    private func writeDeviceSetting(_ frames: [Data], refresh: SettingReadback? = nil) {
        guard canConfigureDevice, !radio.busy else {
            deviceNotice = "请等设备空闲并松开按键后再试。"
            return
        }
        savingDevice = true
        deviceNotice = "正在保存到 DualKey…"
        if !radio.send(frames, finished: { [weak self] result in
            guard let self else { return }
            self.savingDevice = false
            if result == 0 {
                self.deviceNotice = "已保存到 DualKey"
                if refresh == .lights { self.radio.requestLightsRefresh() }
                if refresh == .bindings { self.radio.requestBindingsRefresh() }
            } else if result == 3 {
                self.deviceNotice = "请等设备空闲并松开按键后再试。"
            } else if result == 7 {
                self.deviceNotice = "未收到保存确认；请重连后核对设备设置。"
            } else {
                self.deviceNotice = Wire.describe(result)
            }
        }) {
            savingDevice = false
            deviceNotice = "蓝牙忙，请稍后重试。"
        }
    }
    func recordFromUI() {
        if phrases != nil { finishPhrases(); return }
        if recorder != nil { stop(allowSend: false) } else { start(job: nil) }
    }
    @Published private(set) var testingConnection = false
    @Published private(set) var connectionNotice = ""
    var canTestConnection: Bool {
        settings.engine == .openAI && !isWorking && micRequest == nil &&
            !settings.openAIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func testConnection() {
        guard canTestConnection else { return }
        guard let audio = Bundle.main.url(forResource: "apple-speech-sample", withExtension: "wav") else {
            connectionNotice = "找不到内置测试录音，请检查 App 是否完整。"
            return
        }
        var config = settings
        config.language = .chinese
        config.sendOpenAIKeywords = false
        connectionNotice = ""
        testingConnection = true
        transcribe(audio, config: config, route: nil, connectionTest: true)
    }

    func testAppleSample() {
        guard settings.engine == .appleNetwork, !isWorking, micRequest == nil else { return }
        guard let audio = Bundle.main.url(forResource: "apple-speech-sample", withExtension: "wav") else {
            notice = "未找到随 App 提供的真人测试录音。"
            return
        }
        let config = settings, request = UUID()
        recognizing = true; inference = request
        notice = "正在检查 Apple 语音识别权限…"
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self, self.inference == request else { return }
                guard status == .authorized else {
                    self.inference = nil; self.recognizing = false
                    self.notice = "请在系统设置 → 隐私与安全性中允许语音识别。"
                    return
                }
                self.transcribe(audio, config: config, route: nil)
            }
        }
    }
    func sendPreview() {
        guard canSendPreview else { return }
        send(text: preview, job: nil)
    }
    func cancel() {
        if phrases != nil { abortPhrases("已取消听写。"); return }
        cancelInference?.cancel(); cancelInference = nil
        micRequest = nil; inference = nil; inferenceJob = nil; recognizing = false
        if testingConnection {
            testingConnection = false
            connectionNotice = "已取消连接测试。"
            notice = connectionNotice
            return
        }
        recordingLimit?.cancel(); recorder?.recorder.stop(); recorder = nil; recording = false
        radio.cancel(); notice = "已请求停止。已打进目标的文字需要手动检查。"
    }

    private func startPhrases(job: UInt32?, config: VoiceSettings, mode: DictationMode) throws {
        let typing = mode == .type
        let fallback = typing && job != nil && !radio.supportsParts
        if typing {
            guard let state, state.authorized, state.usb, canType(in: state),
                  (job != nil || state.stage == 0) else {
                throw WireError.message("逐句打字需要已连接的 USB 键盘。也可选择「逐句预览」。")
            }
        }
        let run = PhraseDictation(job: job, config: config, live: typing && !fallback,
                                  fallback: fallback, strategy: strategy)
        run.onResult = { [weak self, weak run] result in
            guard let self, let run, self.phrases === run else { return }
            switch result {
            case .failure(let error): self.abortPhrases(error.localizedDescription)
            case .success(let text):
                let separator = !run.transcript.isEmpty && self.gap ? " " : ""
                run.transcript += separator + text
                self.preview = run.transcript
                if run.live { run.pending.append(text) }
                self.pumpPhrases()
            }
        }
        run.onDrain = { [weak self, weak run] in
            guard let self, let run, self.phrases === run else { return }
            run.drained = true
            self.pumpPhrases()
        }
        try run.start()
        phrases = run
        recording = true
        notice = fallback ? "旧固件将逐句预览，松开后整段打字。" : "分句录音中，停顿约 0.6 秒开始识别。"
        if let job {
            guard radio.send([Wire.op(4, job)], finished: { [weak self, weak run] result in
                guard let self, let run, self.phrases === run, result != 0 else { return }
                self.abortPhrases(Wire.describe(result))
            }) else { abortPhrases("蓝牙忙，无法开始录音。"); return }
        }
        let limit = DispatchWorkItem { [weak self, weak run] in
            guard let self, let run, self.phrases === run else { return }
            self.finishPhrases()
        }
        recordingLimit = limit
        DispatchQueue.main.asyncAfter(deadline: .now()+110, execute: limit)
    }

    private func finishPhrases() {
        guard let run = phrases, recording else { return }
        recordingLimit?.cancel()
        recording = false
        recognizing = true
        notice = "正在处理最后几句…"
        run.finish()
    }

    private func abortPhrases(_ message: String) {
        guard let run = phrases else { return }
        phrases = nil
        run.cancel()
        recordingLimit?.cancel()
        recording = false
        recognizing = false
        let cancelBoard = sending != nil || (run.job != nil && state?.job == run.job)
        sending = nil
        if cancelBoard { radio.cancel() }
        notice = message + (run.live ? " 已输入的内容不会撤回，请核对目标窗口。" : "")
    }

    private func pumpPhrases() {
        guard let run = phrases else { return }
        if run.job != nil || run.live {
            guard let s = state, s.authorized, s.usb, canType(in: s), strategy == run.strategy else {
                abortPhrases("键盘连接或输入设置已改变，已停止。"); return
            }
            if let parent = run.job {
                guard s.job == parent, (1...3).contains(s.stage) else {
                    abortPhrases("键盘已中止听写。"); return
                }
                if s.stage == 3 { finishPhrases() }
                if s.stage == 1 { return }
            } else if s.stage != 0 && (sending == nil || sending != s.job) {
                abortPhrases("键盘已开始其他任务。"); return
            }
            if let id = sending {
                guard s.lastJob == id else { return }
                sending = nil
                lastOutcome = id
                guard s.result == 0 else { abortPhrases(Wire.describe(s.result)); return }
                run.sent += 1
                notice = "已输出第 \(run.sent) 段。"
            }
            guard !radio.busy else { return }
            if let text = run.pending.first {
                let id = radio.manualID()
                do {
                    let frames = try Wire.phraseFrames(text, id: id, parent: run.job, strategy: run.strategy,
                        speed: typingPace.wireValue(supportsFastUnicode: radio.supportsFastUnicode),
                        space: gap && s.draft)
                    sending = id
                    run.pending.removeFirst()
                    guard radio.send(frames, finished: { [weak self, weak run] result in
                        guard let self, let run, self.phrases === run, result != 0 else { return }
                        self.abortPhrases(Wire.describe(result))
                    }) else { abortPhrases("蓝牙传输未启动。"); return }
                } catch { abortPhrases(error.localizedDescription) }
                return
            }
        }
        guard run.drained else { return }
        phrases = nil
        recognizing = false
        if let parent = run.job {
            if run.fallback && !run.transcript.isEmpty && state?.stage == 3 {
                send(text: run.transcript, job: parent)
                return
            }
            skip(parent, failed: run.transcript.isEmpty)
        }
        notice = run.transcript.isEmpty ? "没有检测到语音。" :
            run.live ? "已逐句输出 \(run.sent) 段，请核对目标窗口。" : "逐句识别完成，文字已留在预览。"
    }

    private func start(job: UInt32?) {
        if isWorking || micRequest != nil || (job != nil && radio.busy) {
            if !isWorking && micRequest == nil {
                notice = "蓝牙还在处理上一条指令，请再试一次录音。"
            }
            if let job { skip(job, failed: true) }; return
        }
        let config = settings
        let mode = config.engine == .openAI ? dictationMode : .whole
        do { try config.validate() } catch {
            notice = error.localizedDescription; if let job { skip(job, failed: true) }; return
        }
        let request = UUID(); micRequest = request
        let begin: (Bool) -> Void = { [weak self] allowed in
            guard let self, self.micRequest == request else { return }
            self.micRequest = nil
            if let job, !(self.state?.job == job && self.state?.stage == 1) {
                if self.state?.job == job { self.skip(job, failed: true) }
                return
            }
            guard allowed else {
                self.notice = "请在系统设置 → 隐私与安全性 → 麦克风允许 DualKey Voice。"
                if let job { self.skip(job, failed: true) }; return
            }
            do {
                if mode != .whole {
                    try self.startPhrases(job: job, config: config, mode: mode)
                    return
                }
                let session = try Recording(job: job, settings: config)
                guard session.recorder.prepareToRecord(), session.recorder.record() else {
                    throw WireError.message("麦克风录音未启动")
                }
                self.recorder = session; self.recording = true; self.notice = "正在录音…"
                if let job {
                    let accepted = self.radio.send([Wire.op(4, job)]) { [weak self] result in
                        guard result != 0, self?.recorder?.job == job else { return }
                        self?.stop(allowSend: false)
                    }
                    if !accepted { self.stop(allowSend: false) }
                }
                let limit = DispatchWorkItem { [weak self, weak session] in
                    guard let self, let session, self.recorder === session else { return }
                    self.stop(allowSend: false)
                }
                self.recordingLimit = limit
                DispatchQueue.main.asyncAfter(deadline: .now()+110, execute: limit)
            } catch {
                self.notice = error.localizedDescription
                if let job { self.skip(job, failed: true) }
            }
        }
        func checkMic() {
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: begin(true)
            case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { allowed in DispatchQueue.main.async { begin(allowed) } }
            default: begin(false)
            }
        }
        if config.engine.usesApple && SFSpeechRecognizer.authorizationStatus() != .authorized {
            SFSpeechRecognizer.requestAuthorization { [weak self] status in DispatchQueue.main.async {
                guard let self, self.micRequest == request else { return }
                if status == .authorized { checkMic() }
                else {
                    self.micRequest = nil; self.notice = "请在系统设置 → 隐私与安全性中允许语音识别。"
                    if let job { self.skip(job, failed: true) }
                }
            } }
        } else { checkMic() }
    }
    private func stop(allowSend: Bool) {
        guard let session = recorder else { return }
        recorder = nil; recording = false; recordingLimit?.cancel()
        session.recorder.stop()
        let route = allowSend && !session.settings.engine.previewOnly ? session.job : nil
        if route == nil, let job = session.job { skip(job, failed: false) }
        transcribe(session.file, config: session.settings, route: route, recording: session)
    }
    private func transcribe(_ audio: URL, config: VoiceSettings, route: UInt32?, recording: Recording? = nil,
                            connectionTest: Bool = false) {
        let task = UUID(), epoch = linkEpoch
        let cancellation = SpeechCancellation(); cancelInference = cancellation
        recognizing = true; inference = task; inferenceJob = route
        notice = config.engine.progress
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = withExtendedLifetime(recording) {
                Result { try Speech.recognize(audio, settings: config, cancellation: cancellation) }
            }
            DispatchQueue.main.async {
                guard let self, self.inference == task else { return }
                self.cancelInference = nil; self.inference = nil; self.inferenceJob = nil; self.recognizing = false
                if connectionTest {
                    self.testingConnection = false
                    switch result {
                    case .success(let text):
                        self.connectionNotice = "连接成功 · 样本转写「\(text)」"
                        self.notice = "OpenAI 连接测试成功。"
                    case .failure(let error):
                        self.connectionNotice = "测试失败 · " + error.localizedDescription
                        self.notice = self.connectionNotice
                    }
                    return
                }
                switch result {
                case .success(let text):
                    self.preview = text
                    if let route, self.linkEpoch == epoch, self.state?.job == route, self.state?.stage == 3 {
                        if self.direct || self.state?.s3SwitchCount != nil { self.send(text: text, job: route) }
                        else {
                            self.skip(route, failed: false)
                            self.notice = "识别完成。可编辑后手动发送。"
                        }
                    } else if config.engine.previewOnly {
                        self.notice = "Apple 识别完成（允许联网），结果已留在预览。"
                    } else { self.notice = "识别完成，文字已留在预览。" }
                case .failure(let error):
                    self.notice = error.localizedDescription
                    if let route, self.linkEpoch == epoch { self.skip(route, failed: true) }
                }
            }
        }
    }
    private func skip(_ job: UInt32, failed: Bool) {
        guard state?.job == job, state?.authorized == true else { return }
        let frame = Wire.op(5, job)+Data([failed ? 1 : 0])
        if !radio.send([frame], finished: { _ in }) { cancellationStatus = job }
    }
    private func send(text: String, job: UInt32?) {
        guard let state, state.authorized, state.usb, canType(in: state),
              !radio.busy, sending == nil, state.stage == (job == nil ? 0 : 3), job == nil || job == state.job else {
            notice = "设备暂不能打字。请检查 USB、蓝牙和拨档；文字保留在预览。"
            if let job { skip(job, failed: true) }; return
        }
        if strategy == 3 && !state.supportsMacHex {
            notice = "请先升级 S3 固件，当前键盘不支持 macOS 输入。"
            if let job { skip(job, failed: true) }
            return
        }
        let id = job ?? radio.manualID()
        let prepared = Wire.normalize(text)
        do {
            // The board's draft flag means it has output previous dictation, not that ETX acknowledged the text.
            let frames = try Wire.frames((gap && state.draft && !prepared.isEmpty ? " " : "") + prepared,
                                         job: id, strategy: strategy,
                                         speed: typingPace.wireValue(supportsFastUnicode: radio.supportsFastUnicode))
            sending = id; notice = "正在把文字发给键盘…"
            if !radio.send(frames, finished: { [weak self] result in
                guard let self, result != 0 else { return }
                self.sending = nil; self.notice = Wire.describe(result)
                if let job { self.skip(job, failed: true) }
            }) { sending = nil; notice = "蓝牙忙，请稍后重试。" }
        } catch {
            notice = error.localizedDescription
            if let job { skip(job, failed: true) }
        }
    }
    private func refresh(_ s: WireStatus?) {
        if let s {
            if state?.hasSamePresentation(as: s) != true { state = s }
        } else if state != nil { state = nil }
        let next = encodingSwitch.update(s, strategy: s3Strategy)
        if next != s3Strategy {
            s3Strategy = next
            notice = "S3 已切换到\(encodingName)，下次发送生效。"
        }
        if let run = phrases, run.job != nil || run.live {
            pumpPhrases()
            if s?.authorized == true { return }
        }
        guard let s, s.authorized else {
            if paletteDraft != nil { paletteDraft = nil }
            configured = nil; handledJob = nil; cancellationStatus = nil; lastOutcome = nil; linkEpoch = UUID()
            if let id = recorder?.job, id != 0 { stop(allowSend: false) }
            if sending != nil { sending = nil; notice = "连接中断，请检查目标应用；没有重发。" }
            return
        }
        if let job = cancellationStatus, !radio.busy {
            cancellationStatus = nil; skip(job, failed: true); return
        }
        if let job = recorder?.job, s.job != job { stop(allowSend: false) }
        if s.stage == 5, let sending, s.job == sending, notice != "键盘正在打字…" {
            notice = "键盘正在打字…"
        }
        // A heartbeat or palette read may be finishing when the physical key is
        // pressed. Leave the request pending for the next ACK/status callback.
        if s.stage == 1 && handledJob != s.job && !radio.busy {
            handledJob = s.job; start(job: s.job)
        } else if s.stage == 3 {
            if recorder?.job == s.job { stop(allowSend: true) }
            else if inferenceJob != s.job, sending != s.job, !radio.busy {
                if micRequest != nil {
                    notice = "本段在麦克风启动前已结束。等 App 显示「正在录音」后再说。"
                }
                micRequest = nil
                skip(s.job, failed: true)
            }
        }
        if s.lastJob != 0 && s.lastJob != lastOutcome {
            lastOutcome = s.lastJob
            if sending == s.lastJob {
                sending = nil
                notice = s.result == 0 ? "键盘已完成 USB 输出；请查看目标应用。" : Wire.describe(s.result)
            } else if s.result != 0 && s.result != Wire.recordingSkipped && !recognizing && !recording {
                // A failed Skip is the board acknowledging our local error; keep the more specific message.
                notice = Wire.describe(s.result)
            }
        }
        if s.isESPKeyboard { return }
        let value = commit && !settings.engine.previewOnly && !(settings.engine == .openAI && dictationMode != .whole)
        if s.stage == 0 && !radio.busy && (configured != value || s.configuredEnter != value) {
            radio.send([Data([3,0,value ? 1 : 0])]) { [weak self] r in
                if r == 0 {
                    self?.configured = value
                    outputLog.info("Recording-key Enter configuration confirmed: \(value, privacy: .public)")
                }
            }
        }
    }
}
