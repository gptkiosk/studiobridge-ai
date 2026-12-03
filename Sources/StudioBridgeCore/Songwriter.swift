import Foundation

/// Talks to OpenRouter's chat endpoint. The key is passed in per call and never stored here.
public enum OpenRouter {
    public static let defaultModel = "openrouter/free"
    static let endpoint = URL(string: "https://openrouter.ai/api/v1/chat/completions")!

    public static func request(model: String, system: String, user: String, apiKey: String) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": model,
            "temperature": 0.9,
            // Generous, because some models spend part of this on private reasoning before answering.
            "max_tokens": 6000,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// The assistant's text from a response, or a readable error.
    public static func reply(from data: Data, status: Int) throws -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let error = json?["error"] as? [String: Any] {
            let detail = error["message"] as? String ?? "unknown error"
            switch status {
            case 401: throw ServiceError("OpenRouter did not accept the key. Check it and save it again.")
            case 402: throw ServiceError("The OpenRouter account has no credit for this model. Pick a free model or add credit.")
            case 429: throw ServiceError("OpenRouter is rate-limiting this model right now. Wait a minute and try again.")
            default: throw ServiceError("OpenRouter said: \(detail)")
            }
        }
        guard status == 200 else { throw ServiceError("OpenRouter is unavailable right now (code \(status)).") }
        let message = (json?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]
        if let content = message?["content"] as? String, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return content
        }
        // The free router picks a model per request; naming it tells the user which one to avoid.
        let used = (json?["model"] as? String).map { "The model \($0)" } ?? "The model"
        let thinking = (message?["reasoning"] as? String).map { !$0.isEmpty } ?? false
        throw ServiceError(
            used + (thinking ? " used up its answer thinking and wrote nothing." : " sent back an empty answer.")
                + " Try again, or choose a different model.",
            retryable: true
        )
    }

    public static func chat(model: String, system: String, user: String, apiKey: String, using client: HTTPClient,
                            completion: @escaping (Result<String, Error>) -> Void) {
        client.send(request(model: model, system: system, user: user, apiKey: apiKey)) { result in
            switch result {
            case let .failure(error): completion(.failure(error))
            case let .success((data, response)): completion(Result { try reply(from: data, status: response.statusCode) })
            }
        }
    }
}

/// Builds the "Inspired By" request and reads the answer.
public enum Songwriter {
    static let system = """
    You are a songwriting partner for a beginner musician. You are given a reference song by title, \
    artist and genre. Write a brand-new, original song starting point that shares only its general \
    mood, tempo range and style.

    Rules:
    - Never quote, paraphrase or closely imitate the reference song's lyrics, title or melody.
    - Do not copy its exact chord progression; write a different progression with a similar feel.
    - Do not name the reference song, its artist or any other real artist anywhere in your answer.
    - Keep the chords playable by a beginner on piano.

    Answer with one JSON object and nothing else, in exactly this shape:
    {
      "title": "an original working title",
      "bpm": 96,
      "keyRoot": "A",
      "scale": "minor",
      "groove": "one or two sentences on rhythm, feel and instruments",
      "chords": [{"symbol": "Am7", "notes": [57, 60, 64, 67], "beats": 4}],
      "sections": [{"name": "Verse 1", "lines": ["first line", "second line"]}],
      "musicPrompt": "a one-paragraph description for an instrumental backing-track generator"
    }

    "keyRoot" is a note name such as C, F# or Bb. "scale" is one of: major, minor, dorian, mixolydian, \
    major pentatonic, minor pentatonic, blues. "notes" are MIDI note numbers where 60 is middle C; keep \
    them between 48 and 76. Give 4 to 8 chords that loop well, each lasting 2 or 4 beats. Give these \
    sections in order: Verse 1, Chorus, Verse 2, Bridge, each with 4 to 6 lines.
    """

    public static func userPrompt(title: String, artist: String, genre: String, year: String) -> String {
        var lines = ["Reference song: \"\(title)\" by \(artist.isEmpty ? "unknown artist" : artist)."]
        if !genre.isEmpty { lines.append("Genre: \(genre).") }
        if !year.isEmpty { lines.append("Released: \(year).") }
        lines.append("Write the original song starting point as JSON.")
        return lines.joined(separator: "\n")
    }

    public static func blueprint(for song: SongMatch, model: String, apiKey: String, using client: HTTPClient,
                                 completion: @escaping (Result<VibeBlueprint, Error>) -> Void) {
        let prompt = userPrompt(title: song.title, artist: song.artist, genre: song.genre, year: song.year)
        func attempt(_ remaining: Int) {
            OpenRouter.chat(model: model, system: system, user: prompt, apiKey: apiKey, using: client) { result in
                let outcome = result.flatMap { reply in Result { try VibeBlueprint.parse(reply: reply) } }
                // An empty or garbled answer is common with small free models and usually fine on
                // a second ask (the free router may also pick a different model).
                if case let .failure(error) = outcome, (error as? ServiceError)?.retryable == true, remaining > 0 {
                    attempt(remaining - 1)
                } else {
                    completion(outcome)
                }
            }
        }
        attempt(2)
    }
}
