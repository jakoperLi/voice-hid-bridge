import AVFoundation
import Foundation
import Speech

struct VoiceSettings {
    enum Language: String, CaseIterable {
        case chinese = "zh", english = "en"

        func label(for engine: Engine) -> String {
            switch (self, engine) {
            case (.chinese, .whisper): "中文为主（中英混说）"
            case (.english, .whisper): "纯英文"
            case (.chinese, _): "中文为主"
            case (.english, _): "英文为主"
            }
        }
    }

    enum Engine: Hashable {
        case appleLocal, appleNetwork, whisper, openAI
        var usesApple: Bool { self == .appleLocal || self == .appleNetwork }
        var allowsNetwork: Bool { self == .appleNetwork || self == .openAI }
        var previewOnly: Bool { self == .appleNetwork }
        var languagePreferenceKey: String { usesApple ? "language" : (self == .openAI ? "openAILanguage" : "whisperLanguage") }
        func preferredLanguage(_ preferences: UserDefaults) -> Language {
            preferences.string(forKey: languagePreferenceKey).flatMap(Language.init(rawValue:)) ?? .chinese
        }
        var progress: String {
            switch self {
            case .appleLocal: "macOS 正在本机识别…"
            case .appleNetwork: "Apple 正在识别（允许联网）…"
            case .openAI: "正在上传录音并由 OpenAI 转写…"
            case .whisper: "本机 Whisper 正在识别…"
            }
        }
    }

    static let accurateModel = "ggml-large-v3-turbo-q5_0.bin"
    static let fastModel = "ggml-base.bin"

    var executable: String
    var model: String
    var language: Language
    var vocabulary: String
    var rtlEDAHints = false
    var automaticPunctuation = true
    var supplementChinesePunctuation = false
    var engine: Engine = .appleLocal

    var openAIKey = ""
    var openAIVocabulary = ""
    var sendOpenAIKeywords = false

    var openAIKeywords: [String] {
        guard engine == .openAI, sendOpenAIKeywords else { return [] }
        return SpeechHints.phrases(custom: openAIVocabulary, includeRTLEDA: false)
    }

    var hintPhrases: [String] {
        guard !engine.allowsNetwork else { return [] }
        return SpeechHints.phrases(custom: vocabulary, includeRTLEDA: rtlEDAHints)
    }

    static func modelPath(_ filename: String) -> String {
        let root = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        return root.appendingPathComponent(".tools/whisper").appendingPathComponent(filename).path
    }

    static func defaults() -> VoiceSettings {
        let preferred = modelPath(accurateModel)
        let available = FileManager.default.isReadableFile(atPath: preferred)
        return VoiceSettings(executable: "/opt/homebrew/bin/whisper-cli",
                             model: available ? preferred : modelPath(fastModel),
                             language: .chinese, vocabulary: "Scala, NoC, RC32, Kalman, dependency, package, Claude Code")
    }
    func validate() throws {
        if engine.usesApple { return }
        if engine == .openAI { _ = try TranscriptionKey.validated(openAIKey); return }
        guard executable.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: executable) else {
            throw WireError.message("找不到 whisper-cli。请在设置里选择已安装的工具。")
        }
        guard model.hasPrefix("/"), FileManager.default.isReadableFile(atPath: model) else {
            throw WireError.message("找不到可读的 Whisper 多语言模型。请在设置里选择 ggml 模型文件。")
        }
    }
}

final class Recording {
    let recorder: AVAudioRecorder
    let directory: URL
    let file: URL
    let job: UInt32?
    let settings: VoiceSettings
    init(job: UInt32?, settings: VoiceSettings) throws {
        self.job = job
        self.settings = settings
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("dualkey-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        file = directory.appendingPathComponent("capture.wav")
        do {
            recorder = try AVAudioRecorder(url: file, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000.0, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
            ])
        } catch {
            try? FileManager.default.removeItem(at: directory); throw error
        }
    }
    deinit { recorder.stop(); try? FileManager.default.removeItem(at: directory) }
}

final class SpeechCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var stop: (() -> Void)?
    private var stopped = false
    func install(_ action: @escaping () -> Void) {
        lock.lock()
        if stopped { lock.unlock(); action() }
        else { stop = action; lock.unlock() }
    }
    func clear() { lock.lock(); stop = nil; lock.unlock() }
    func cancel() {
        lock.lock(); stopped = true; let action = stop; stop = nil; lock.unlock()
        action?()
    }
    func check() throws {
        lock.lock(); defer { lock.unlock() }
        if stopped { throw WireError.message("已取消语音识别") }
    }
}

enum Speech {
    private enum WhisperError: Error { case metalUnavailable }

    static func normalizeTranscript(_ raw: String) -> String {
        let text = Wire.normalize(raw)
        return text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
    }

    static func recognize(_ audio: URL, settings: VoiceSettings, cancellation: SpeechCancellation? = nil) throws -> String {
        try settings.validate()
        try checkAudio(audio)
        try cancellation?.check()
        if settings.engine == .openAI {
            return try OpenAITranscription.recognize(audio, settings: settings, cancellation: cancellation)
        }
        if settings.engine.usesApple { return try recognizeApple(audio, settings: settings, cancellation: cancellation) }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("dualkey-stt-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temp) }
        let deadline = DispatchTime.now() + 75
        let prompt = SpeechHints.whisperPrompt(phrases: settings.hintPhrases,
                                              language: settings.language,
                                              automaticPunctuation: settings.automaticPunctuation)
        func transcribe(cpuOnly: Bool) throws -> String {
            try cancellation?.check()
            let attempt = cpuOnly ? "cpu" : "auto"
            let output = temp.appendingPathComponent("transcript-\(attempt)")
            let logURL = temp.appendingPathComponent("whisper-\(attempt).log")
            guard FileManager.default.createFile(atPath: logURL.path, contents: nil) else {
                throw WireError.message("无法建立本地识别日志")
            }
            let log = try FileHandle(forWritingTo: logURL)
            defer { try? log.close() }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: settings.executable)
            process.arguments = (cpuOnly ? ["--no-gpu"] : []) +
                ["-m", settings.model, "-f", audio.path, "-l", settings.language.rawValue,
                 "-otxt", "-of", output.path, "-nt", "--prompt", prompt]
            process.currentDirectoryURL = temp
            process.standardOutput = FileHandle.nullDevice; process.standardError = log
            let done = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in done.signal() }
            try process.run()
            cancellation?.install { if process.isRunning { process.terminate() } }
            defer { cancellation?.clear() }
            if done.wait(timeout: deadline) != .success {
                if process.isRunning { process.terminate() }
                throw WireError.message("本地识别超时。请选「速度优先（Base）」或缩短本段。")
            }
            try cancellation?.check()
            let logText = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
            if settings.language == .chinese && logText.localizedCaseInsensitiveContains("model is not multilingual") {
                throw WireError.message("当前 Whisper 模型只支持英文。中文为主时请选择 Turbo 或 Base 多语言模型。")
            }
            guard process.terminationStatus == 0 else {
                let lines = logText.split(separator: "\n")
                let errors = lines.filter { line in
                    let lower = line.lowercased()
                    return lower.contains("error") || lower.contains("failed")
                }
                if !cpuOnly && errors.contains(where: { $0.localizedCaseInsensitiveContains("metal") }) {
                    throw WhisperError.metalUnavailable
                }
                let detail = errors.first ?? lines.last ?? ""
                throw WireError.message("本地识别失败。\(detail.prefix(240))")
            }
            let text = normalizeTranscript(try String(contentsOf: output.appendingPathExtension("txt"), encoding: .utf8))
            guard !text.isEmpty else { throw WireError.message("未识别到语音") }
            return text
        }
        do { return try transcribe(cpuOnly: false) }
        catch WhisperError.metalUnavailable { return try transcribe(cpuOnly: true) }
    }

    private final class Outcome: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Result<String, Error>?
        let done = DispatchSemaphore(value: 0)
        func set(_ result: Result<String, Error>) {
            lock.lock(); defer { lock.unlock() }
            guard value == nil else { return }
            value = result; done.signal()
        }
        func get() throws -> String {
            lock.lock(); defer { lock.unlock() }
            return try value?.get() ?? ""
        }
    }

    private static func recognizeApple(_ audio: URL, settings: VoiceSettings, cancellation: SpeechCancellation?) throws -> String {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw WireError.message("请在系统设置里允许「语音识别」。")
        }
        let locale = Locale(identifier: settings.language == .english ? "en-US" : "zh-CN")
        let network = settings.engine.allowsNetwork
        guard let recognizer = SFSpeechRecognizer(locale: locale) else {
            throw WireError.message("Apple 识别不支持所选语言。")
        }
        if !network && !recognizer.supportsOnDeviceRecognition {
            throw WireError.message("这台 Mac 的该语言没有可用的本机识别资源。可改语言，或在 App 中选择 Whisper；未调用云端。")
        }
        recognizer.queue = OperationQueue()
        let request = SFSpeechURLRecognitionRequest(url: audio)
        // false allows Apple's service to choose the route; it does not force the server.
        request.requiresOnDeviceRecognition = !network
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        request.addsPunctuation = settings.automaticPunctuation
        if !network { request.contextualStrings = Array(settings.hintPhrases.prefix(100)) }
        let out = Outcome()
        let task = recognizer.recognitionTask(with: request) { result, error in
            if let result, result.isFinal {
                let transcript = result.bestTranscription
                let raw = transcript.formattedString
                let formatted = settings.language == .chinese && settings.automaticPunctuation && settings.supplementChinesePunctuation
                    ? SpeechPunctuation.supplementChinese(raw, segments: transcript.segments.map {
                        .init(range: $0.substringRange, start: $0.timestamp, duration: $0.duration)
                    })
                    : raw
                let text = normalizeTranscript(formatted)
                out.set(text.isEmpty ? .failure(WireError.message("未识别到语音")) : .success(text))
            } else if let error {
                let hint = network
                    ? "请确认 macOS「系统设置 → 键盘 → 听写」已开启，以及 Mac 已联网。"
                    : "可在「设置 → 识别引擎」选择「Whisper（本机）」再试。"
                let mode = network ? "Apple 识别（允许联网）" : "Apple 本机识别"
                out.set(.failure(WireError.message("\(mode)失败：\(error.localizedDescription)。\(hint)")))
            }
        }
        cancellation?.install {
            task.cancel()
            out.set(.failure(WireError.message("已取消语音识别")))
        }
        defer { cancellation?.clear() }
        guard out.done.wait(timeout: .now()+60) == .success else {
            task.cancel(); throw WireError.message(network ? "Apple 识别（允许联网）超时" : "系统本机识别超时")
        }
        try cancellation?.check()
        return try out.get()
    }

    static func checkAudio(_ url: URL) throws {
        let audio: AVAudioFile
        do { audio = try AVAudioFile(forReading: url) }
        catch { throw WireError.message("无法读取录音文件：\(error.localizedDescription)") }
        let rate = audio.processingFormat.sampleRate
        let length = audio.length
        guard Double(length) >= rate*0.22, Double(length) <= rate*121,
              let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 4096) else {
            throw WireError.message("录音太短、太长或无法读取。请等录音开始后说几秒再停录。")
        }
        // Reading again after the final frame can throw eofErr instead of returning an empty buffer.
        var remaining = length
        while remaining > 0 {
            let count = AVAudioFrameCount(min(remaining, AVAudioFramePosition(buffer.frameCapacity)))
            do { try audio.read(into: buffer, frameCount: count) }
            catch { throw WireError.message("无法读取录音文件：\(error.localizedDescription)") }
            guard buffer.frameLength > 0 else { break }
            remaining -= AVAudioFramePosition(buffer.frameLength)
            if let values = buffer.floatChannelData?[0] {
                var energy: Float = 0
                for i in 0..<Int(buffer.frameLength) { energy += values[i]*values[i] }
                if energy / Float(buffer.frameLength) > 0.000013 { return }
            }
        }
        throw WireError.message("录音音量过低或为空。请检查 Mac 的输入设备和输入音量，再录一段。")
    }
}
