import Foundation

enum SpeechPunctuation {
    struct Segment {
        let range: NSRange
        let start: TimeInterval
        let duration: TimeInterval
    }

    struct Counts {
        var comma = 0
        var period = 0
        var question = 0
    }

    static func counts(in text: String) -> Counts {
        text.reduce(into: Counts()) { counts, character in
            switch character {
            case "，", ",": counts.comma += 1
            case "。", ".", "．": counts.period += 1
            case "?", "？": counts.question += 1
            default: break
            }
        }
    }

    private static func isHan(_ char: Character) -> Bool {
        guard let scalar = char.unicodeScalars.first else { return false }
        return (0x3400...0x9FFF).contains(scalar.value) || (0x20000...0x2FA1F).contains(scalar.value)
    }

    static func supplementChinese(_ text: String, segments: [Segment]) -> String {
        let result = NSMutableString(string: text)
        // Avoid second-guessing the recognizer when it already supplies phrasing marks.
        if counts(in: text).comma == 0 {
            var edits: [NSRange] = []
            for (left, right) in zip(segments, segments.dropFirst()) {
                let pause = right.start - (left.start + left.duration)
                guard left.duration > 0, right.duration > 0, pause.isFinite, pause >= 0.65,
                      let before = Range(left.range, in: text), let after = Range(right.range, in: text),
                      before.upperBound <= after.lowerBound else { continue }
                let separator = before.upperBound..<after.lowerBound
                guard text[separator].allSatisfy(\.isWhitespace),
                      text[..<before.upperBound].reversed().prefix(3).filter(isHan).count == 3,
                      text[after.lowerBound...].prefix(3).filter(isHan).count == 3 else { continue }
                edits.append(NSRange(separator, in: text))
            }
            if !edits.isEmpty && zip(edits, edits.dropFirst()).allSatisfy({ NSMaxRange($0.0) < $0.1.location }) {
                for edit in edits.reversed() { result.replaceCharacters(in: edit, with: "，") }
            }
        }
        let trimmed = (result as String).trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = trimmed.last, isHan(last), last != "吗", last != "嗎", last != "么", last != "麼",
           trimmed.filter(isHan).count >= 4 {
            return trimmed + "。"
        }
        return trimmed
    }
}
