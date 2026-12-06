import Foundation

/// Music generation through OpenRouter's Google Lyria 3 models.
///
/// OpenRouter documents audio output for chat completions as a stream of server-sent events
/// whose chunks carry base64 audio at `choices[0].delta.audio.data`. Its pages do not say what
/// audio format the Lyria models return, so the reader below accepts the common containers and
/// treats anything unrecognised as raw 16-bit audio. `Diagnostics` records what actually came
/// back so that a wrong guess can be corrected from a real response.
public enum MusicGenerator {
    public enum Kind: String, CaseIterable {
        case clip, instrumental, song

        public var model: String {
            return self == .clip ? "google/lyria-3-clip-preview" : "google/lyria-3-pro-preview"
        }

        public var title: String {
            switch self {
            case .clip: return "Short backing clip"
            case .instrumental: return "Full instrumental"
            case .song: return "Full song with AI vocals"
            }
        }

        /// The price OpenRouter listed on 2026-12-02. Shown as a guide; OpenRouter's bill is the truth.
        public var priceHint: String {
            return self == .clip ? "about $0.04" : "about $0.08"
        }

        public var fileName: String {
            switch self {
            case .clip: return "Backing clip"
            case .instrumental: return "Instrumental"
            case .song: return "Full song"
            }
        }
    }

    public struct Output: Equatable {
        public let audio: Data
        public let fileExtension: String
        /// Any text the model sent along (for a sung song, usually its lyrics).
        public let text: String
        /// True when the format was not recognised and the audio was wrapped as a WAV on a guess.
        public let guessedFormat: Bool
    }

    static let endpoint = URL(string: "https://openrouter.ai/api/v1/chat/completions")!

    // MARK: Prompt

    public static func prompt(for kind: Kind, blueprint: VibeBlueprint, lyrics: String) -> String {
        var parts: [String] = []
        let description = blueprint.musicPrompt.isEmpty ? blueprint.groove : blueprint.musicPrompt
        if !description.isEmpty { parts.append(description) }
        if let hook = blueprint.hookDescription, !hook.isEmpty {
            parts.append("Anchor the arrangement around this exact hook: \(hook)")
        }
        parts.append("Tempo: \(blueprint.bpm) BPM. Key: \(blueprint.key.title).")
        if !blueprint.chords.isEmpty {
            parts.append("Chord progression, repeating: " + blueprint.chords.map { $0.symbol }.joined(separator: " - ") + ".")
        }
        switch kind {
        case .clip:
            parts.append("Make a short instrumental loop with no vocals of any kind.")
        case .instrumental:
            parts.append("Make a complete radio-ready instrumental hit song with clear dynamic arrangement: tight intro, grooved Verse 1, lifting Pre-Chorus, wide high-energy Chorus, Verse 2, Chorus, contrasting Bridge breakdown, big Final Chorus payoff, and clean ending. No vocals of any kind, so that a singer can perform over it.")
        case .song:
            parts.append("Make a complete radio-ready song with clear, expressive sung lead vocals and dynamic hit-song arrangement (tight verses, lifting pre-chorus, wide anthemic chorus, contrasting bridge, big final chorus). Sing exactly these lyrics, following the section labels:")
            parts.append(lyrics.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return parts.joined(separator: "\n")
    }

    public static func request(for kind: Kind, prompt: String, apiKey: String) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "model": kind.model,
            "modalities": ["text", "audio"],
            "stream": true,
            "messages": [["role": "user", "content": prompt]],
        ])
        return request
    }

    // MARK: Reading the response

    public static func parse(body: Data, status: Int) throws -> Output {
        let text = String(data: body, encoding: .utf8) ?? ""
        var fragments: [String] = []
        var words = ""

        func take(_ json: [String: Any]) throws {
            if let error = json["error"] as? [String: Any] {
                throw failure(status: (error["code"] as? NSNumber)?.intValue ?? status, detail: error["message"] as? String)
            }
            for choice in json["choices"] as? [[String: Any]] ?? [] {
                // "delta" while streaming, "message" if the whole answer arrives at once.
                for holder in ["delta", "message"] {
                    guard let part = choice[holder] as? [String: Any] else { continue }
                    if let audio = part["audio"] as? [String: Any] {
                        if let data = audio["data"] as? String, !data.isEmpty { fragments.append(data) }
                        if let transcript = audio["transcript"] as? String { words += transcript }
                    }
                    if let content = part["content"] as? String { words += content }
                }
            }
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"), let json = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [String: Any] {
            try take(json)
        } else {
            for line in text.components(separatedBy: .newlines) {
                guard line.hasPrefix("data:") else { continue }      // skips comments and blank lines
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { break }
                if let json = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] {
                    try take(json)
                }
            }
        }

        guard status == 200 else { throw failure(status: status, detail: nil) }
        guard let audio = decode(fragments), !audio.isEmpty else {
            throw ServiceError("The music model answered without any audio. Nothing should have been charged; try again.")
        }
        let container = self.container(for: audio)
        return Output(
            audio: container.data,
            fileExtension: container.fileExtension,
            text: words.trimmingCharacters(in: .whitespacesAndNewlines),
            guessedFormat: container.guessed
        )
    }

    private static func failure(status: Int, detail: String?) -> ServiceError {
        switch status {
        case 401: return ServiceError("OpenRouter did not accept the key. Sign in again.")
        case 402: return ServiceError("Your OpenRouter account has no credit. Music generation is paid; add credit at openrouter.ai and try again.")
        case 403: return ServiceError("OpenRouter blocked the request: the key's spending limit may have been reached.")
        case 429: return ServiceError("OpenRouter is rate-limiting music generation right now. Wait a minute and try again.")
        default:
            if let detail = detail, !detail.isEmpty { return ServiceError("OpenRouter said: \(detail)") }
            return ServiceError("Music generation is unavailable right now (code \(status)).")
        }
    }

    /// Fragments are normally pieces of one base64 string; if that does not decode, each is
    /// tried as a complete base64 string of its own.
    static func decode(_ fragments: [String]) -> Data? {
        guard !fragments.isEmpty else { return nil }
        if let whole = Data(base64Encoded: fragments.joined(), options: .ignoreUnknownCharacters), !whole.isEmpty,
           fragments.count == 1 || !fragments.dropLast().contains(where: { $0.hasSuffix("=") }) {
            return whole
        }
        var data = Data()
        for fragment in fragments {
            guard let piece = Data(base64Encoded: fragment, options: .ignoreUnknownCharacters) else { return nil }
            data.append(piece)
        }
        return data
    }

    /// Names the audio container from its first bytes. Unknown data is assumed to be raw 16-bit
    /// stereo at 48 kHz (Lyria's native format as far as is known) and wrapped as a WAV.
    static func container(for audio: Data) -> (data: Data, fileExtension: String, guessed: Bool) {
        let head = [UInt8](audio.prefix(12))
        func starts(_ text: String, at offset: Int = 0) -> Bool {
            let bytes = Array(text.utf8)
            return head.count >= offset + bytes.count && Array(head[offset..<offset + bytes.count]) == bytes
        }
        if starts("RIFF") { return (audio, "wav", false) }
        if starts("ID3") || (head.count > 1 && head[0] == 0xFF && head[1] & 0xE0 == 0xE0) { return (audio, "mp3", false) }
        if starts("fLaC") { return (audio, "flac", false) }
        if starts("OggS") { return (audio, "ogg", false) }
        if starts("ftyp", at: 4) { return (audio, "m4a", false) }
        return (wav(pcm16: audio, sampleRate: 48_000, channels: 2), "wav", true)
    }

    public static func wav(pcm16: Data, sampleRate: UInt32, channels: UInt16) -> Data {
        func le32(_ value: UInt32) -> [UInt8] { return [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8(value >> 24)] }
        func le16(_ value: UInt16) -> [UInt8] { return [UInt8(value & 0xFF), UInt8(value >> 8)] }
        let size = UInt32(pcm16.count)
        var header: [UInt8] = Array("RIFF".utf8) + le32(36 + size) + Array("WAVEfmt ".utf8)
        header += le32(16) + le16(1) + le16(channels) + le32(sampleRate)
        header += le32(sampleRate * UInt32(channels) * 2) + le16(channels * 2) + le16(16)
        header += Array("data".utf8) + le32(size)
        return Data(header) + pcm16
    }

    /// A short, key-free record of one attempt, written next to the song for troubleshooting.
    public static func diagnostics(kind: Kind, status: Int, body: Data, result: Result<Output, Error>) -> String {
        var lines = ["time: \(ISO8601DateFormatter().string(from: Date()))", "model: \(kind.model)", "http status: \(status)", "response bytes: \(body.count)"]
        let text = String(data: body.prefix(400), encoding: .utf8) ?? "(not text)"
        lines.append("response start: " + text.replacingOccurrences(of: "\n", with: " ⏎ ").prefix(300))
        switch result {
        case let .success(output):
            lines.append("audio bytes: \(output.audio.count)")
            lines.append("saved as: \(output.fileExtension)" + (output.guessedFormat ? " (format not recognised; assumed raw 48 kHz stereo)" : ""))
            lines.append("audio start (hex): " + output.audio.prefix(16).map { String(format: "%02x", $0) }.joined(separator: " "))
            lines.append("text characters: \(output.text.count)")
        case let .failure(error):
            lines.append("failed: \(error.localizedDescription)")
        }
        return lines.joined(separator: "\n") + "\n\n"
    }
}
