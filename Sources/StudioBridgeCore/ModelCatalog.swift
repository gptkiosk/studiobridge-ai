import Foundation

/// One entry in OpenRouter's public model list.
public struct ModelInfo: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let isFree: Bool
    public let contextLength: Int

    public init(id: String, name: String, isFree: Bool, contextLength: Int = 0) {
        self.id = id
        self.name = name
        self.isFree = isFree
        self.contextLength = contextLength
    }
}

/// OpenRouter's model list. The endpoint is public, so no key is sent.
public enum ModelCatalog {
    static let endpoint = URL(string: "https://openrouter.ai/api/v1/models")!

    /// Models that write text and nothing else, free ones first, then by name.
    public static func parse(_ data: Data) throws -> [ModelInfo] {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let items = json["data"] as? [[String: Any]] else {
            throw ServiceError("The model list could not be read.")
        }
        let models: [ModelInfo] = items.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            let outputs = (item["architecture"] as? [String: Any])?["output_modalities"] as? [String]
            // Text-only models. Music and speech models also list "text" among their outputs, are
            // billed per song or per second rather than per word, and cannot write a blueprint.
            if let outputs = outputs, outputs != ["text"] { return nil }
            let pricing = item["pricing"] as? [String: Any] ?? [:]
            let free = id.hasSuffix(":free") || id == OpenRouter.defaultModel
                || (isZero(pricing["prompt"]) && isZero(pricing["completion"]))
            return ModelInfo(
                id: id,
                name: (item["name"] as? String) ?? id,
                isFree: free,
                contextLength: (item["context_length"] as? NSNumber)?.intValue ?? 0
            )
        }
        return models.sorted { first, second in
            if first.isFree != second.isFree { return first.isFree }
            return first.name.localizedCaseInsensitiveCompare(second.name) == .orderedAscending
        }
    }

    private static func isZero(_ value: Any?) -> Bool {
        if let text = value as? String, let number = Double(text) { return number == 0 }
        if let number = value as? NSNumber { return number.doubleValue == 0 }
        return false
    }

    /// Models whose name or id contains every word typed, ignoring case.
    public static func filter(_ models: [ModelInfo], text: String, freeOnly: Bool) -> [ModelInfo] {
        let words = text.lowercased().split(whereSeparator: { $0 == " " }).map(String.init)
        return models.filter { model in
            if freeOnly && !model.isFree { return false }
            let haystack = (model.name + " " + model.id).lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    public static func load(using client: HTTPClient, completion: @escaping (Result<[ModelInfo], Error>) -> Void) {
        client.send(URLRequest(url: endpoint)) { result in
            switch result {
            case let .failure(error):
                completion(.failure(error))
            case let .success((data, response)):
                guard response.statusCode == 200 else {
                    completion(.failure(ServiceError("The model list is unavailable right now (code \(response.statusCode)).")))
                    return
                }
                completion(Result { try parse(data) })
            }
        }
    }
}
