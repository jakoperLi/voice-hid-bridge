import Foundation

@main
enum SpeechPunctuationTests {
    static func main() {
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
