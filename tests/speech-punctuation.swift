import Foundation

@main
enum SpeechPunctuationTests {
    static func main() throws {
        var detector = PauseDetector(rate: 16000)
        var parts = [[Float]]()
        let speech = [Float](repeating: 0.08, count: 8000)
        let silence = [Float](repeating: 0, count: 9600)
        detector.append(silence + silence) { parts.append($0) }
        detector.append(speech + silence.dropLast(1)) { parts.append($0) }
        precondition(parts.isEmpty)
        detector.append([0] + speech + silence.prefix(3000) + speech) { parts.append($0) }
        precondition(parts.count == 1)
        detector.finish { parts.append($0) }
        detector.finish { parts.append($0) }
        precondition(parts.count == 2 && parts[1].filter { $0 != 0 }.count == 16000)
        detector.append([Float](repeating: 0.08, count: 16000*12+1600)) { parts.append($0) }
        precondition(parts.count == 3 && parts[2].count == 16000*12)
        detector.finish { parts.append($0) }
        precondition(parts.count == 4)
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        for part in parts {
            try PhraseDictation.write(part, rate: 16000, file: wav)
            try Speech.checkAudio(wav)
        }
        print("Pause detection, short pauses, continuous speech, final flush and WAV validation passed")
        var settings = VoiceSettings.defaults()
        settings.engine = .openAI
        settings.vocabulary = "private-term"
        settings.rtlEDAHints = true
        precondition(settings.hintPhrases.isEmpty && !settings.engine.previewOnly && !settings.engine.usesApple)
        precondition(VoiceSettings.Engine.appleNetwork.previewOnly)
        precondition((try? settings.validate()) == nil)
        settings.openAIKey = "test\r\nInjected: value"
        precondition((try? settings.validate()) == nil)
        settings.openAIKey = " test-token "
        try settings.validate()
        settings.openAIVocabulary = "Chisel，chisel、时序收敛\nAXI4-Lite; setup time"
        let sample = URL(fileURLWithPath: "tests/fixtures/apple-speech-sample.wav")
        try Speech.checkAudio(sample)
        let audio = try Data(contentsOf: sample)
        let request = try OpenAITranscription.request(audio: audio, settings: settings)
        precondition(request.httpBody?.range(of: audio) != nil)
        let cancelled = SpeechCancellation()
        cancelled.cancel()
        precondition((try? Speech.recognize(sample, settings: settings, cancellation: cancelled)) == nil)
        precondition(request.url?.absoluteString == "https://api.openai.com/v1/audio/transcriptions")
        precondition(request.httpMethod == "POST" && request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        let body = String(decoding: request.httpBody!, as: UTF8.self)
        precondition(body.contains("gpt-transcribe") && body.contains("RIFF"))
        precondition(body.contains("languages[]\"\r\n\r\nzh") && body.contains("languages[]\"\r\n\r\nen"))
        precondition(!body.contains("private-term") && !body.contains("test-token"))
        precondition(!body.contains("keywords[]") && !body.contains("Chisel"))
        settings.sendOpenAIKeywords = true
        precondition(settings.openAIKeywords == ["Chisel", "时序收敛", "AXI4-Lite", "setup time"])
        let hinted = try OpenAITranscription.request(audio: Data(), settings: settings)
        let form = String(decoding: hinted.httpBody!, as: UTF8.self)
        precondition(form.components(separatedBy: "keywords[]").count == 5)
        for term in settings.openAIKeywords {
            precondition(form.contains("name=\"keywords[]\"\r\n\r\n\(term)\r\n"))
        }
        precondition(!form.contains("private-term") && !form.contains("Verilog"))
        settings.engine = .appleNetwork
        precondition(settings.openAIKeywords.isEmpty && settings.hintPhrases.isEmpty)
        let reply = Data(#"{"text":" 測試 OpenAI。 ","languages":[{"code":"zh"}]}"#.utf8)
        let transcript = try OpenAITranscription.decode(reply, status: 200)
        precondition(transcript == "测试 OpenAI。")
        for status in [401, 403, 429, 500] {
            precondition((try? OpenAITranscription.decode(reply, status: status)) == nil)
        }
        for invalid in ["{}", "not json", #"{"text":" "}"#] {
            precondition((try? OpenAITranscription.decode(Data(invalid.utf8), status: 200)) == nil)
        }
        print("OpenAI multipart, privacy, JSON and error checks passed")
        let text = Speech.normalizeTranscript(" 中文測試，Scala 通過了。可以嗎？\n English, too. Ready? ")
        precondition(text == "中文测试，Scala 通过了。可以吗？  English, too. Ready?")
        let counts = SpeechPunctuation.counts(in: text)
        precondition(counts.comma == 2 && counts.period == 2 && counts.question == 2)

        let raw = "先测试一下 然后比较效果"
        let left = SpeechPunctuation.Segment(range: NSRange(location: 0, length: 5), start: 0, duration: 1)
        let right = SpeechPunctuation.Segment(range: NSRange(location: 6, length: 6), start: 2, duration: 1)
        let noPause = SpeechPunctuation.Segment(range: right.range, start: 1.2, duration: 1)
        precondition(SpeechPunctuation.supplementChinese(raw, segments: [left, right]) == "先测试一下，然后比较效果。")
        precondition(SpeechPunctuation.supplementChinese(raw, segments: [left, noPause]) == raw + "。")
        precondition(SpeechPunctuation.supplementChinese(raw + "？", segments: [left, right]) == "先测试一下，然后比较效果？")
        precondition(SpeechPunctuation.supplementChinese("检查 v1.17", segments: []) == "检查 v1.17")
        precondition(SpeechPunctuation.supplementChinese("这个可以吗", segments: []) == "这个可以吗")
        print("Transcript normalization preserves Chinese and English punctuation; optional supplementation respects timing")
    }
}
