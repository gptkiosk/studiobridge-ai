import Foundation

/// Phases of a line-by-line vocal mastery training loop.
public enum LineTrainerPhase: Equatable {
    case idle
    case guideListen
    case countIn(beat: Int) // 1, 2, 3, 4
    case userSing
    case review(score: Int, mastered: Bool, hadVoice: Bool)
}

/// Scores a singer's live pitch samples on a single lyric line against the line's guide melody
/// notes (or the song's active `MusicalKey` when no guide notes exist).
public struct LinePitchScorer {
    public var masteryThreshold: Int
    private var totalCredit: Double = 0
    private var sampleCount: Int = 0

    public init(masteryThreshold: Int = 78) {
        self.masteryThreshold = min(max(masteryThreshold, 40), 98)
    }

    public mutating func reset() {
        totalCredit = 0
        sampleCount = 0
    }

    /// Records one live pitch reading during the singer's turn.
    public mutating func record(_ reading: TunerReading, targetNotes: [UInt8], activeKey: MusicalKey) {
        sampleCount += 1
        let pc = ((reading.midiNote % 12) + 12) % 12
        let absCents = abs(reading.cents)

        let inTarget: Bool
        if !targetNotes.isEmpty {
            let targetPCs = Set(targetNotes.map { Int($0) % 12 })
            // Accept either a guide melody note or any note in the active musical key (guide notes weigh best)
            inTarget = targetPCs.contains(pc) || activeKey.contains(UInt8(min(max(reading.midiNote, 0), 127)))
        } else {
            inTarget = activeKey.contains(UInt8(min(max(reading.midiNote, 0), 127)))
        }

        if inTarget {
            if absCents <= 35 {
                totalCredit += 1.0
            } else if absCents <= 50 {
                totalCredit += 0.7
            } else {
                totalCredit += 0.4
            }
        } else {
            // One semitone off: small partial credit only if very close to a scale tone
            totalCredit += 0.1
        }
    }

    /// True if enough voiced pitch samples arrived to judge the line fairly.
    public var hasEnoughVoice: Bool {
        return sampleCount >= 4
    }

    /// Current pitch accuracy score (0...100).
    public var score: Int {
        guard hasEnoughVoice else { return 0 }
        return min(100, max(0, Int((totalCredit / Double(sampleCount) * 100.0).rounded())))
    }

    /// True when the singer sang clearly and met or exceeded `masteryThreshold`.
    public var isMastered: Bool {
        return hasEnoughVoice && score >= masteryThreshold
    }
}

/// Tracks which lyric lines have been mastered and their best pitch scores during a session.
public struct LineTrainerProgress: Equatable {
    public var masteredLines: Set<Int> = []
    public var bestScores: [Int: Int] = [:]

    public init() {}

    public mutating func recordAttempt(line: Int, score: Int, mastered: Bool) {
        bestScores[line] = max(bestScores[line] ?? 0, score)
        if mastered {
            masteredLines.insert(line)
        }
    }

    /// Returns the next line index after `current` (wrapping to an earlier unmastered line if needed),
    /// or `nil` when all lines are mastered.
    public func nextLine(after current: Int, totalLines: Int) -> Int? {
        guard totalLines > 0 else { return nil }
        for idx in (current + 1)..<totalLines {
            if !masteredLines.contains(idx) { return idx }
        }
        for idx in 0..<min(current, totalLines) {
            if !masteredLines.contains(idx) { return idx }
        }
        return nil
    }
}
