import Foundation

/// The network, behind a protocol so tests can stand in for it.
public protocol HTTPClient {
    /// Performs the request off the main thread and calls back on the main thread.
    func send(_ request: URLRequest, completion: @escaping (Result<(Data, HTTPURLResponse), Error>) -> Void)
}

public struct ServiceError: LocalizedError, Equatable {
    public let message: String
    /// True when simply asking again may well succeed (an empty or malformed AI answer).
    public let retryable: Bool
    public init(_ message: String, retryable: Bool = false) {
        self.message = message
        self.retryable = retryable
    }
    public var errorDescription: String? { return message }
}

/// `URLSession.dataTask` with completion handlers: available on macOS 11 and never blocks the
/// MIDI or audio threads.
public final class URLSessionHTTPClient: HTTPClient {
    private let session: URLSession

    public init(timeout: TimeInterval = 120) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        session = URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest, completion: @escaping (Result<(Data, HTTPURLResponse), Error>) -> Void) {
        session.dataTask(with: request) { data, response, error in
            let result: Result<(Data, HTTPURLResponse), Error>
            if let error = error {
                result = .failure(ServiceError("No connection: \(error.localizedDescription)"))
            } else if let data = data, let http = response as? HTTPURLResponse {
                result = .success((data, http))
            } else {
                result = .failure(ServiceError("The server sent nothing back."))
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }
}

/// A song found by the lookup, used only as a style reference.
public struct SongMatch: Identifiable, Equatable, Codable {
    public let id: Int
    public let title: String
    public let artist: String
    public let album: String
    public let genre: String
    public let year: String

    public init(id: Int, title: String, artist: String, album: String = "", genre: String = "", year: String = "") {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.genre = genre
        self.year = year
    }

    public var summary: String {
        return [artist, genre, year].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Song lookup through Apple's public iTunes Search API, which needs no key.
public enum SongLookup {
    public static func request(for term: String) -> URLRequest? {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var components = URLComponents(string: "https://itunes.apple.com/search") else { return nil }
        components.queryItems = [
            URLQueryItem(name: "term", value: trimmed),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "15"),
        ]
        guard let url = components.url else { return nil }
        return URLRequest(url: url)
    }

    public static func parse(_ data: Data) throws -> [SongMatch] {
        struct Response: Decodable {
            struct Item: Decodable {
                let trackId: Int?
                let trackName: String?
                let artistName: String?
                let collectionName: String?
                let primaryGenreName: String?
                let releaseDate: String?
            }
            let results: [Item]
        }
        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw ServiceError("The song search sent back something unreadable.")
        }
        return response.results.compactMap { item in
            guard let id = item.trackId, let title = item.trackName, let artist = item.artistName else { return nil }
            return SongMatch(
                id: id,
                title: title,
                artist: artist,
                album: item.collectionName ?? "",
                genre: item.primaryGenreName ?? "",
                year: String((item.releaseDate ?? "").prefix(4))
            )
        }
    }

    /// Puts the most likely original first and keeps five. The search often ranks karaoke and
    /// tribute versions above the real recording, so a result is preferred when its artist and
    /// its exact title were named in what the user typed and it is not labelled as a cover.
    public static func rank(_ matches: [SongMatch], for term: String) -> [SongMatch] {
        let typed = term.lowercased()
        func score(_ match: SongMatch) -> Int {
            var points = 0
            if !match.artist.isEmpty && typed.contains(match.artist.lowercased()) { points += 2 }
            if !match.title.isEmpty && typed.contains(match.title.lowercased()) { points += 2 }
            let label = (match.title + " " + match.album + " " + match.genre).lowercased()
            let coverWords = ["karaoke", "originally performed", "tribute", "cover", "instrumental", "lullaby", "made famous"]
            if coverWords.contains(where: { label.contains($0) }) { points -= 2 }
            return points
        }
        let ordered = matches.enumerated().sorted { first, second in
            let a = score(first.element), b = score(second.element)
            return a != b ? a > b : first.offset < second.offset     // keep the search's order otherwise
        }
        return Array(ordered.map { $0.element }.prefix(5))
    }

    public static func search(_ term: String, using client: HTTPClient, completion: @escaping (Result<[SongMatch], Error>) -> Void) {
        guard let request = request(for: term) else {
            completion(.failure(ServiceError("Type a song title and artist first.")))
            return
        }
        client.send(request) { result in
            switch result {
            case let .failure(error):
                completion(.failure(error))
            case let .success((data, response)):
                guard response.statusCode == 200 else {
                    completion(.failure(ServiceError("The song search is unavailable right now (code \(response.statusCode)).")))
                    return
                }
                completion(Result { rank(try parse(data), for: term) })
            }
        }
    }
}
