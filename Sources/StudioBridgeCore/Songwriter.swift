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
            "temperature": 0.85,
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

/// Songwriting category / lyrical angle selector so songs match proven popular song archetypes.
public enum LyricStyleAngle: String, CaseIterable, Identifiable, Codable {
    case auto
    case storytelling
    case catchyHook
    case heartbreak
    case feelGood
    case groove
    case anthem
    case rawAcoustic

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: return "Auto (match genre)"
        case .storytelling: return "Storytelling"
        case .catchyHook: return "Catchy Pop Hook"
        case .heartbreak: return "Heartbreak / Honest"
        case .feelGood: return "Feel-Good / Party"
        case .groove: return "Groove / Confident"
        case .anthem: return "Anthem / Driving"
        case .rawAcoustic: return "Raw / Acoustic"
        }
    }

    public var direction: String {
        switch self {
        case .auto:
            return "Match the most natural hit-song category for the genre (storytelling, catchy hook, groove, anthem, or honest confession)."
        case .storytelling:
            return "Storytelling song: clear narrative arc across Verse 1 (setup with real people/places/moments) -> Chorus (memorable payoff or twist) -> Verse 2 (how things changed) -> Bridge (turning point) -> Final Chorus."
        case .catchyHook:
            return "Catchy Pop Hit: ultra-singable conversational lines, rhythmic repetition, tight 4-line verses, tension-building Pre-Chorus, and an instant earworm Chorus hook that repeats the title cleanly."
        case .heartbreak:
            return "Honest Heartbreak / Confession: raw, relatable first-person speech, specific real memories (a car ride, a missed text, a jacket left behind), and a chorus that hits straight in the chest."
        case .feelGood:
            return "Feel-Good / Party Anthem: upbeat, fun, weekend/celebration energy, call-and-response lines, bounce in the phrasing, and a big sing-along chorus."
        case .groove:
            return "Smooth Groove / Confident R&B-Funk: pocket-driven phrasing, effortless swagger or late-night flirtation, internal rhymes, and a silky repeating chorus refrain."
        case .anthem:
            return "Driving Anthem: bold, direct, momentum-building verses that explode into a huge shout-along chorus and a soaring bridge breakdown."
        case .rawAcoustic:
            return "Raw Singer-Songwriter / Acoustic: plainspoken human truth, intimate conversational phrasing, zero fluff or melodrama, and a timeless refrain."
        }
    }
}

/// Builds the "Inspired By" request using hit-song structure playbooks and genre-authentic lyric craft.
public enum Songwriter {
    /// Hit-song structure & lyric craft modeled on real chart-tested songwriting playbooks.
    static let lyricCraft = """
    Hit song structure & lyric craft playbook:
    - Follow a proven hit song structure suited to the genre (default: Verse 1 -> Pre-Chorus -> Chorus -> Verse 2 -> Pre-Chorus -> Chorus -> Bridge -> Final Chorus; Country/Folk may use Verse 1 -> Chorus -> Verse 2 -> Chorus -> Bridge -> Final Chorus; Hip-Hop may lead with Chorus -> Verse 1 -> Chorus -> Verse 2 -> Bridge -> Final Chorus).
    - Write like real human speech that sounds natural sung out loud — conversational, direct, rhythmic, and memorable. Never write pretentious or abstract poetry.
    - Give each section a clear job:
      * Verse 1: ground the listener immediately in a real situation, person, or moment (concrete everyday life, dialogue, actions, memories). Keep verses 4 to 8 lines with tight prosody.
      * Pre-Chorus (when used): 2 to 4 shorter, rising lines that build unmistakable anticipation into the chorus.
      * Chorus: the emotional & melodic centerpiece — 4 to 6 lines built around ONE sticky, singable hook line containing the title (repeated cleanly so anyone can sing it after one listen). Direct emotion is welcome and powerful here.
      * Verse 2: advance the story or raise the stakes with the EXACT same rhythm and syllable count as Verse 1 so the vocal melody repeats seamlessly.
      * Bridge: 4 lines that flip the perspective, reveal a twist, or shift the rhythmic cadence before the Final Chorus lands hardest.
      * Final Chorus: bring the hook home with full payoff (can add a crisp 1-2 line tag/outro).
    - Prosody & singability: match syllable counts and stressed beats across corresponding lines; use clean, natural rhyme schemes (ABAB, AABB, ABCB, or internal rhymes for R&B/Hip-Hop); favor open vowels on held notes.
    - STRICT AI-CLICHÉ BAN (NEVER use these unless the user's topic explicitly asks for them):
      No lamps, lanterns, paper lanterns, streetlamps, porch lights, flickering bulbs, amber glow, golden glow, neon lights, shadows on the wall, static, echoes in the dark, whispers in the wind, ghosts in the hallway, concrete jungle, heart on fire, chasing dreams, broken wings, we will rise, against the world, or dancing in the rain.
    """

    static let copyRules = """
    Rules about the reference:
    - It is a style reference only. Never quote, paraphrase or closely imitate its lyrics, its title or its melody.
    - Do not copy its exact chord progression; write a different one with a similar feel.
    - Do not name the reference song, its artist or any other real artist in the title, lyrics or musicPrompt.
    """

    /// Returns a genre-authentic hit songwriting & structure playbook matched to the reference genre/title.
    public static func genrePlaybook(for genre: String, title: String = "") -> String {
        let lower = (genre + " " + title).lowercased()
        if lower.contains("country") || lower.contains("americana") || lower.contains("bluegrass") {
            return "Genre Playbook (Country / Americana): Classic Nashville hit craft — plainspoken storytelling, real everyday places and moments, relatable characters, conversational humor or heart, and a clever title hook/turn in the chorus. Structure: Verse 1 -> Chorus -> Verse 2 -> Chorus -> Bridge -> Final Chorus."
        }
        if lower.contains("hip") || lower.contains("rap") || lower.contains("trap") || lower.contains("drill") {
            return "Genre Playbook (Hip-Hop / Rap): Tight rhythmic cadence, multisyllabic and internal rhymes, sharp punchlines, vivid real-world specifics, and an instantly quotable 4-line hook. Structure: Chorus -> Verse 1 (8 lines) -> Chorus -> Verse 2 (8 lines) -> Bridge -> Final Chorus."
        }
        if lower.contains("r&b") || lower.contains("rnb") || lower.contains("soul") || lower.contains("funk") || lower.contains("motown") {
            return "Genre Playbook (R&B / Soul / Funk): Pocket-driven, smooth conversational phrasing, intimate warmth or confident groove, natural vocal run space, and a sticky repeating chorus refrain. Structure: Verse 1 -> Pre-Chorus -> Chorus -> Verse 2 -> Pre-Chorus -> Chorus -> Bridge -> Final Chorus."
        }
        if lower.contains("rock") || lower.contains("punk") || lower.contains("metal") || lower.contains("grunge") || lower.contains("alt") {
            return "Genre Playbook (Rock / Alt): Direct attitude, gritty concrete scenes, strong rhythmic stress, tension in the verse/pre-chorus, and a huge shout-along chorus. Structure: Verse 1 -> Pre-Chorus -> Chorus -> Verse 2 -> Chorus -> Bridge -> Final Chorus."
        }
        if lower.contains("blues") || lower.contains("jazz") || lower.contains("folk") || lower.contains("acoustic") {
            return "Genre Playbook (Blues / Jazz / Folk): Plainspoken human truth, wit, timeless conversational storytelling, call-and-response or classic refrain feel. Structure: Verse 1 -> Chorus -> Verse 2 -> Chorus -> Bridge -> Final Chorus."
        }
        if lower.contains("electronic") || lower.contains("edm") || lower.contains("house") || lower.contains("dance") || lower.contains("disco") {
            return "Genre Playbook (Dance / Electronic / Pop): Crisp, concise, high-energy lines, hypnotic pre-chorus build, and an explosive, chantable chorus hook built for the drop. Structure: Verse 1 -> Pre-Chorus -> Chorus -> Verse 2 -> Pre-Chorus -> Chorus -> Bridge -> Final Chorus."
        }
        return "Genre Playbook (Modern Pop / Contemporary Hit): Direct, conversational everyday speech, relatable real-life moments, tight 4-to-6-line verses with matching syllable cadence, a lifting Pre-Chorus, an instant earworm Chorus hook repeating the title, a contrasting Bridge, and a big Final Chorus."
    }

    static let system = """
    You are a hit songwriter and producer working with a musician. You write brand-new, original, \
    radio-ready songs that belong naturally to the requested genre, era, and mood using proven hit \
    song structures and authentic everyday lyrics.

    Work in this order. First, in "styleNotes", describe in three to five sentences how hit songs in \
    this genre are structured and written: the section arc, vocal cadence, rhyme habits, conversational \
    tone, chorus hook style, and groove. Describe style only. Then write the song so that it follows \
    those notes.

    \(copyRules)

    \(lyricCraft)

    Keep the chords playable by a beginner on piano, and make sure the "musicPrompt" explicitly \
    describes the hit song arrangement dynamics (intro, tight verse groove, lifting pre-chorus, \
    wide energetic chorus, contrasting bridge, big final chorus, clean ending).

    Answer with one JSON object and nothing else, in exactly this shape and field order:
    {
      "styleNotes": "how hit songs in this genre are structured and written",
      "title": "an original, catchy working title used as the chorus hook",
      "bpm": 96,
      "keyRoot": "A",
      "scale": "minor",
      "groove": "one or two sentences on rhythm, feel and instruments",
      "chords": [{"symbol": "Am7", "notes": [57, 60, 64, 67], "beats": 4}],
      "sections": [{"name": "Verse 1", "lines": ["first line", "second line"]}],
      "musicPrompt": "a one-paragraph production brief for the backing-track generator including dynamic song structure"
    }

    "keyRoot" is a note name such as C, F# or Bb. "scale" is one of: major, minor, dorian, mixolydian, \
    major pentatonic, minor pentatonic, blues. "notes" are MIDI note numbers where 60 is middle C; keep \
    them between 48 and 76. Give 4 to 8 chords that loop well, each lasting 2 or 4 beats.
    """

    /// For rewriting the words of an existing song idea without touching its music.
    static let lyricsSystem = """
    You are a hit songwriter. You are given a reference song (as a style reference only), \
    notes on its style, a genre playbook, and the tempo, key and title of a new original song. \
    Write a complete new set of radio-ready lyrics with full hit-song structure.

    \(copyRules)

    \(lyricCraft)

    Answer with one JSON object and nothing else, in exactly this shape:
    {"sections": [{"name": "Verse 1", "lines": ["first line", "second line"]}]}
    """

    public static func userPrompt(title: String, artist: String, genre: String, year: String, theme: String = "",
                                  hook: RecordedHook? = nil, angle: LyricStyleAngle = .auto) -> String {
        var lines: [String] = []
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty {
            lines.append("Reference song: \"\(cleanTitle)\" by \(artist.isEmpty ? "unknown artist" : artist).")
            if !genre.isEmpty { lines.append("Genre: \(genre).") }
            if !year.isEmpty { lines.append("Released: \(year).") }
        } else {
            lines.append("No reference song was given — write an original hit song shaped directly by the musician's recorded hook below.")
        }
        lines.append(genrePlaybook(for: genre, title: cleanTitle))
        lines.append("Lyric Category / Angle: \(angle.direction)")
        if let hook = hook {
            if hook.usageMode.includesNotesPrompt {
                lines.append("Musician's recorded instrument hook (MUST be the core hook of the song): \(hook.promptDescription)")
                lines.append("Keep the song's bpm near \(hook.bpm) BPM" + (hook.key.map { " and in the key of \($0.title)" } ?? "") + ", and feature this exact hook prominently in the chords, groove, and musicPrompt.")
            } else {
                lines.append("The musician will layer their own recorded \(hook.instrument.title) hook directly into the mix.")
                lines.append("Lock the song's tempo to \(hook.bpm) BPM" + (hook.key.map { " and key to \($0.title)" } ?? "") + ", and leave clean musical pocket for their \(hook.instrument.title.lowercased()) hook.")
            }
        }
        let subject = theme.trimmingCharacters(in: .whitespacesAndNewlines)
        if !subject.isEmpty { lines.append("What the new song should be about: \(subject)") }
        lines.append("Write the original song as JSON with full hit-song structure.")
        return lines.joined(separator: "\n")
    }

    public static func lyricsPrompt(blueprint: VibeBlueprint, theme: String, angle: LyricStyleAngle = .auto) -> String {
        var lines: [String] = []
        if let reference = blueprint.reference, !reference.isEmpty { lines.append("Reference song (style only): \(reference).") }
        if let notes = blueprint.styleNotes, !notes.isEmpty { lines.append("Style notes: \(notes)") }
        lines.append(genrePlaybook(for: blueprint.reference ?? "", title: blueprint.title))
        lines.append("Lyric Category / Angle: \(angle.direction)")
        lines.append("New song title: \(blueprint.title). Tempo: \(blueprint.bpm) BPM. Key: \(blueprint.key.title).")
        if !blueprint.groove.isEmpty { lines.append("Groove: \(blueprint.groove)") }
        let subject = theme.trimmingCharacters(in: .whitespacesAndNewlines)
        if !subject.isEmpty { lines.append("What the song should be about: \(subject)") }
        lines.append("Write the new hit-structure lyrics as JSON.")
        return lines.joined(separator: "\n")
    }

    public static func blueprint(for song: SongMatch?, theme: String = "", hook: RecordedHook? = nil,
                                 angle: LyricStyleAngle = .auto,
                                 model: String, apiKey: String, using client: HTTPClient,
                                 completion: @escaping (Result<VibeBlueprint, Error>) -> Void) {
        let prompt = userPrompt(
            title: song?.title ?? "",
            artist: song?.artist ?? "",
            genre: song?.genre ?? "",
            year: song?.year ?? "",
            theme: theme,
            hook: hook,
            angle: angle
        )
        OpenRouter.ask(model: model, system: system, user: prompt, apiKey: apiKey, using: client,
                       read: { try VibeBlueprint.parse(reply: $0) }, completion: completion)
    }
}
