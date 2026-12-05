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

extension OpenRouter {
    /// Asks, reads the answer with `read`, and asks again (up to `retries` more times) when the
    /// answer is empty or garbled. That is common with small free models and usually fine on a
    /// second ask; the free router may also pick a different model.
    public static func ask<Value>(model: String, system: String, user: String, apiKey: String, using client: HTTPClient,
                                  retries: Int = 2, read: @escaping (String) throws -> Value,
                                  completion: @escaping (Result<Value, Error>) -> Void) {
        chat(model: model, system: system, user: user, apiKey: apiKey, using: client) { result in
            let outcome = result.flatMap { reply in Result { try read(reply) } }
            if case let .failure(error) = outcome, (error as? ServiceError)?.retryable == true, retries > 0 {
                ask(model: model, system: system, user: user, apiKey: apiKey, using: client,
                    retries: retries - 1, read: read, completion: completion)
            } else {
                completion(outcome)
            }
        }
    }
}

/// Builds the "Inspired By" request and reads the answer.
public enum Songwriter {
    /// How the lyrics must be written. Shared by the first draft and by "write new lyrics".
    static let lyricCraft = """
    How to write the lyrics:
    - Lead with feeling, not plot. Choose the one mood the song lives in (the user's subject, if \
    given, is where that mood comes from) and make every line deepen it. The listener should feel \
    it before they understand it.
    - Write in pictures. Each line should put something in front of the listener's senses: light, \
    colour, weather, texture, a sound, a smell, a small physical detail, a movement of the body. \
    Prefer one striking image to a sentence of explanation.
    - Do not narrate or explain. No "then", "because", "so I", no step-by-step account of events, no \
    lines whose job is to make the story make sense. Leave gaps; let images sit next to each other \
    and imply the rest. Fragments are welcome; lines need not be full sentences.
    - Use metaphor and comparison freely, and let one or two images return and change through the \
    song so it feels like one world.
    - Say the feeling sideways. Never name it flatly ("I feel sad", "I miss you so much"); show what \
    it does to the room, the body, the sky.
    - Avoid worn-out images such as "heart on fire", "chasing dreams", "neon lights", "broken wings", \
    "we will rise", "against the world" and "dancing in the rain". Find fresh ones.
    - Use the vocabulary, attitude and level of slang that the reference's genre really uses.
    - Build the chorus around one short, memorable hook line that contains the title and is sung at \
    least twice. The chorus is the feeling at full strength, in the simplest words of the song.
    - Shape the emotion, not the storyline: verses are close and quiet in detail, the pre-chorus \
    lifts, the chorus opens wide, the bridge shows the feeling from a new angle.
    - Make it sound good sung: open vowels on long notes, internal rhyme and repeated sounds, one \
    rhyme scheme per section, and similar syllable counts in matching lines.
    - Give these sections in order: Verse 1 (6 to 8 lines), Pre-Chorus (2 to 4), Chorus (4 to 6), \
    Verse 2 (6 to 8), Bridge (4).
    """

    static let copyRules = """
    Rules about the reference:
    - It is a style reference only. Never quote, paraphrase or closely imitate its lyrics, its title or its melody.
    - Do not copy its exact chord progression; write a different one with a similar feel.
    - Do not name the reference song, its artist or any other real artist in the title, lyrics or musicPrompt.
    """

    static let system = """
    You are an experienced songwriter working with a beginner musician. You are given a reference \
    song by title, artist and genre. Write a brand-new, original song that a fan of the reference \
    would recognise as belonging to the same genre, era and mood.

    Work in this order. First, in "styleNotes", describe in three to five sentences how songs like \
    the reference are written: the mood they create and how, the kind of imagery and vocabulary, \
    point of view, line length and rhyme habits, how the chorus hook works, and the groove. \
    Describe style only. Then write the song so that it follows those notes.

    \(copyRules)

    \(lyricCraft)

    Keep the chords playable by a beginner on piano.

    Answer with one JSON object and nothing else, in exactly this shape and field order:
    {
      "styleNotes": "how songs like the reference are written",
      "title": "an original working title, used as the chorus hook",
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
    them between 48 and 76. Give 4 to 8 chords that loop well, each lasting 2 or 4 beats.
    """

    /// For rewriting the words of an existing song idea without touching its music.
    static let lyricsSystem = """
    You are an experienced songwriter. You are given a reference song (as a style reference only), \
    notes on its style, and the tempo, key and title of a new original song. Write a complete new \
    set of lyrics for the new song.

    \(copyRules)

    \(lyricCraft)

    Answer with one JSON object and nothing else, in exactly this shape:
    {"sections": [{"name": "Verse 1", "lines": ["first line", "second line"]}]}
    """

    public static func userPrompt(title: String, artist: String, genre: String, year: String, theme: String = "",
                                  hook: RecordedHook? = nil) -> String {
        var lines: [String] = []
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty {
            lines.append("Reference song: \"\(cleanTitle)\" by \(artist.isEmpty ? "unknown artist" : artist).")
            if !genre.isEmpty { lines.append("Genre: \(genre).") }
            if !year.isEmpty { lines.append("Released: \(year).") }
        } else {
            lines.append("No reference song was given — write an original song shaped directly by the musician's recorded hook below.")
        }
        if let hook = hook {
            if hook.usageMode.includesNotesPrompt {
                lines.append("Musician's recorded instrument hook (MUST be the core hook of the song): \(hook.promptDescription)")
                lines.append("Keep the song's bpm near \(hook.bpm) BPM" + (hook.key.map { " and in the key of \($0.title)" } ?? "") + ", and feature this exact hook prominently in the chords, groove, and musicPrompt.")
            } else {
                // Actual Hook mode: lock tempo & key and leave musical space for the musician's actual recorded stem.
                lines.append("The musician will layer their own recorded \(hook.instrument.title) hook directly into the mix.")
                lines.append("Lock the song's tempo to \(hook.bpm) BPM" + (hook.key.map { " and key to \($0.title)" } ?? "") + ", and leave clean musical pocket for their \(hook.instrument.title.lowercased()) hook.")
            }
        }
        let subject = theme.trimmingCharacters(in: .whitespacesAndNewlines)
        if !subject.isEmpty { lines.append("What the new song should be about: \(subject)") }
        lines.append("Write the original song as JSON.")
        return lines.joined(separator: "\n")
    }

    public static func lyricsPrompt(blueprint: VibeBlueprint, theme: String) -> String {
        var lines: [String] = []
        if let reference = blueprint.reference, !reference.isEmpty { lines.append("Reference song (style only): \(reference).") }
        if let notes = blueprint.styleNotes, !notes.isEmpty { lines.append("Style notes: \(notes)") }
        lines.append("New song title: \(blueprint.title). Tempo: \(blueprint.bpm) BPM. Key: \(blueprint.key.title).")
        if !blueprint.groove.isEmpty { lines.append("Groove: \(blueprint.groove)") }
        let subject = theme.trimmingCharacters(in: .whitespacesAndNewlines)
        if !subject.isEmpty { lines.append("What the song should be about: \(subject)") }
        lines.append("Write the new lyrics as JSON.")
        return lines.joined(separator: "\n")
    }

    public static func blueprint(for song: SongMatch?, theme: String = "", hook: RecordedHook? = nil,
                                 model: String, apiKey: String, using client: HTTPClient,
                                 completion: @escaping (Result<VibeBlueprint, Error>) -> Void) {
        let prompt = userPrompt(
            title: song?.title ?? "",
            artist: song?.artist ?? "",
            genre: song?.genre ?? "",
            year: song?.year ?? "",
            theme: theme,
            hook: hook
        )
        OpenRouter.ask(model: model, system: system, user: prompt, apiKey: apiKey, using: client,
                       read: { try VibeBlueprint.parse(reply: $0) }, completion: completion)
    }
}
