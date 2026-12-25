import AVFoundation
import Foundation

enum DictationMode: Int, CaseIterable {
    case whole, preview, type
    var title: String {
        switch self {
        case .whole: "整段识别"
        case .preview: "逐句预览"
        case .type: "逐句打字"
        }
    }
}

// Process fixed 20 ms windows regardless of the microphone's callback size.
struct PauseDetector {
    let rate: Int
    private var remainder = [Float]()
    private var audio = [Float]()
    private var voiced = 0, quiet = 0
    init(rate: Int) { self.rate = rate }

    mutating func append(_ samples: [Float], emit: ([Float]) -> Void) {
        remainder += samples
        let width = rate / 50
        var start = 0
        while start + width <= remainder.count {
            let frame = remainder[start..<(start+width)]
            start += width
            let energy = frame.reduce(Float(0)) { $0 + $1 * $1 } / Float(width)
            audio.append(contentsOf: frame)
            if energy > 0.000025 {
                voiced += 1
                quiet = 0
            } else if voiced == 0 {
                // Keep 200 ms of lead-in for soft consonants.
                if audio.count > width * 10 { audio.removeFirst(width) }
            } else { quiet += 1 }
            if quiet >= 30 || audio.count >= rate * 12 { flush(emit) }
        }
        remainder.removeFirst(start)
    }

    mutating func finish(_ emit: ([Float]) -> Void) {
        audio += remainder
        remainder.removeAll()
        flush(emit)
    }

    private mutating func flush(_ emit: ([Float]) -> Void) {
        if voiced >= 5 {
            // Very short final words still need a valid minimum WAV duration.
            if audio.count < rate/4 { audio += Array(repeating: 0, count: rate/4-audio.count) }
            emit(audio)
        }
        audio.removeAll()
        voiced = 0
        quiet = 0
    }
}

// Capture and network work use separate serial queues. A slow response never
// blocks microphone capture, and the next request cannot overtake it.
final class PhraseDictation {
    let job: UInt32?
    let live: Bool
    let fallback: Bool
    let strategy: UInt8
    var pending = [String]()
    var transcript = ""
    var drained = false
    var sent = 0
    private let engine = AVAudioEngine()
    private let capture = DispatchQueue(label: "voice.capture")
    private let requests = DispatchQueue(label: "voice.phrases")
    private let cancellation = SpeechCancellation()
    private var detector: PauseDetector!
    private var installed = false
    private let config: VoiceSettings
    var onResult: (Result<String, Error>) -> Void = { _ in }
    var onDrain: () -> Void = {}

    init(job: UInt32?, config: VoiceSettings, live: Bool, fallback: Bool, strategy: UInt8) {
        self.job = job
        self.config = config
        self.live = live
        self.fallback = fallback
        self.strategy = strategy
    }

    func start() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate >= 8000,
              format.commonFormat == .pcmFormatFloat32, !format.isInterleaved else {
            throw WireError.message("麦克风格式不可用，请检查输入设备或改用整段识别。")
        }
        detector = PauseDetector(rate: Int(format.sampleRate))
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            self?.capture.async { [weak self] in
                guard let self else { return }
                self.detector.append(samples) { self.enqueue($0, rate: format.sampleRate) }
            }
        }
        installed = true
        do { try engine.start() } catch { cancel(); throw error }
    }

    private func stopInput() {
        guard installed else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        installed = false
    }

    func cancel() { cancellation.cancel(); stopInput() }

    func finish() {
        stopInput()
        capture.async { [weak self] in
            guard let self else { return }
            let rate = Double(self.detector.rate)
            self.detector.finish { self.enqueue($0, rate: rate) }
            self.requests.async {
                DispatchQueue.main.async { self.onDrain() }
            }
        }
    }

    static func write(_ audio: [Float], rate: Double, file: URL) throws {
        let wav = try AVAudioFile(forWriting: file, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ])
        let count = AVAudioFrameCount(audio.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: wav.processingFormat, frameCapacity: count),
              let channel = buffer.floatChannelData?[0] else { throw WireError.message("无法准备分句录音。") }
        buffer.frameLength = count
        audio.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: audio.count) }
        try wav.write(from: buffer)
    }

    private func enqueue(_ audio: [Float], rate: Double) {
        requests.async { [weak self] in
            guard let self, (try? self.cancellation.check()) != nil else { return }
            let result = Result<String, Error> {
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
                defer { try? FileManager.default.removeItem(at: dir) }
                let file = dir.appendingPathComponent("phrase.wav")
                try Self.write(audio, rate: rate, file: file)
                return try Speech.recognize(file, settings: self.config, cancellation: self.cancellation)
            }
            if case .failure = result { self.cancellation.cancel() }
            DispatchQueue.main.async { self.onResult(result) }
        }
    }
}
