import Foundation

/// Works out when each lyric line starts from the words a speech model heard in the vocal.
///
/// The lyric words and the heard words are lined up as two sequences (longest common
/// subsequence with a tolerant comparison), so misheard words, extra ad-libs and repeated
/// choruses are skipped over instead of throwing everything after them out.
public enum LyricAligner {
    public struct Word: Equatable {
        public let text: String
        public let time: Double

        public init(text: String, time: Double) {
            self.text = text
            self.time = time
        }
    }

    public struct Outcome: Equatable {
        /// The start of each line, in seconds, in order.
        public let times: [Double]
        /// The share of lyric words that were found in the recording, 0...1.
        public let matched: Double
    }

    /// Below this share of matched words the recording is probably not these lyrics.
    public static let minimumMatch = 0.4

    static func normalize(_ text: String) -> String {
        return String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// Equal, or close enough to be the same sung word ("goin" / "going", "lantern" / "lanterns").
    static func similar(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard a.count >= 4, b.count >= 4 else { return false }
        if a.hasPrefix(b) || b.hasPrefix(a) { return abs(a.count - b.count) <= 2 }
        guard abs(a.count - b.count) <= 1 else { return false }
        // One substitution, insertion or deletion.
        let x = Array(a), y = Array(b)
        var i = 0, j = 0, edits = 0
        while i < x.count && j < y.count {
            if x[i] == y[j] { i += 1; j += 1; continue }
            edits += 1
            if edits > 1 { return false }
            if x.count > y.count { i += 1 } else if y.count > x.count { j += 1 } else { i += 1; j += 1 }
        }
        return edits + (x.count - i) + (y.count - j) <= 1
    }

    public static func align(lines: [String], words: [Word]) -> Outcome? {
        // Every lyric word, with the line it belongs to and its place in that line.
        var lyric: [(text: String, line: Int, index: Int)] = []
        for (line, text) in lines.enumerated() {
            let tokens = text.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "\u{2014}" }).map { normalize(String($0)) }.filter { !$0.isEmpty }
            for (index, token) in tokens.enumerated() { lyric.append((token, line, index)) }
        }
        let heard = words.map { (text: normalize($0.text), time: $0.time) }.filter { !$0.text.isEmpty }
        guard !lyric.isEmpty, !heard.isEmpty, !lines.isEmpty else { return nil }

        // best[i][j] = the most words that can be matched using lyric[i...] and heard[j...].
        let n = lyric.count, m = heard.count
        var best = [[Int32]](repeating: [Int32](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                var value = max(best[i + 1][j], best[i][j + 1])
                if similar(lyric[i].text, heard[j].text) { value = max(value, best[i + 1][j + 1] + 1) }
                best[i][j] = value
            }
        }

        // Walk it back, taking the earliest match each time.
        var firstHit = [Double?](repeating: nil, count: lines.count)   // estimated start of each line
        var matches = 0
        var i = 0, j = 0
        while i < n && j < m {
            if similar(lyric[i].text, heard[j].text) && best[i][j] == best[i + 1][j + 1] + 1 {
                matches += 1
                if firstHit[lyric[i].line] == nil {
                    // If the line's opening words were missed, step back a little for each one.
                    firstHit[lyric[i].line] = max(0, heard[j].time - Double(lyric[i].index) * 0.3)
                }
                i += 1
                j += 1
            } else if best[i + 1][j] == best[i][j] {
                i += 1
            } else {
                j += 1
            }
        }
        let share = Double(matches) / Double(n)
        guard share >= minimumMatch else { return nil }

        // Fill lines that were not heard from their neighbours, then make the times run forward.
        let known = firstHit.enumerated().compactMap { item in item.element.map { (item.offset, $0) } }
        guard let first = known.first, let last = known.last else { return nil }
        var times = [Double](repeating: 0, count: lines.count)
        for line in 0..<lines.count {
            if let time = firstHit[line] {
                times[line] = time
            } else if line < first.0 {
                times[line] = max(0, first.1 - Double(first.0 - line) * 3)
            } else if line > last.0 {
                times[line] = last.1 + Double(line - last.0) * 3
            } else {
                let before = known.last { $0.0 < line }!, after = known.first { $0.0 > line }!
                let fraction = Double(line - before.0) / Double(after.0 - before.0)
                times[line] = before.1 + (after.1 - before.1) * fraction
            }
        }
        for line in 1..<max(times.count, 1) where times[line] < times[line - 1] {
            times[line] = times[line - 1]
        }
        return Outcome(times: times.map { ($0 * 100).rounded() / 100 }, matched: share)
    }

    /// Reads the service's answer: {"words": [{"w": "word", "t": 1.23}, ...]}.
    public static func words(from data: Data, status: Int) throws -> [Word] {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status == 200, let items = json?["words"] as? [[String: Any]] {
            return items.compactMap { item in
                guard let text = item["w"] as? String, let time = (item["t"] as? NSNumber)?.doubleValue else { return nil }
                return Word(text: text, time: time)
            }
        }
        if let message = json?["error"] as? String, !message.isEmpty { throw ServiceError(message) }
        throw ServiceError("The timing service answered in a way the app did not understand (code \(status)).")
    }
}
