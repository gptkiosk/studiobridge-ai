import XCTest
@testable import StudioBridgeCore

final class ModelCatalogTests: XCTestCase {
    private let json = Data(#"""
    {"data": [
      {"id": "openai/gpt-big", "name": "OpenAI: GPT Big", "context_length": 128000,
       "architecture": {"output_modalities": ["text"]}, "pricing": {"prompt": "0.000003", "completion": "0.00001"}},
      {"id": "google/gemma-4-31b-it:free", "name": "Google: Gemma 4 31B (free)", "context_length": 262144,
       "architecture": {"output_modalities": ["text"]}, "pricing": {"prompt": "0", "completion": "0"}},
      {"id": "google/lyria-3-pro-preview", "name": "Google: Lyria 3 Pro",
       "architecture": {"output_modalities": ["text", "audio"]}, "pricing": {"prompt": "0", "completion": "0"}},
      {"id": "openrouter/free", "name": "Free Models Router",
       "architecture": {"output_modalities": ["text"]}, "pricing": {"prompt": "-1", "completion": "-1"}},
      {"name": "no id"}
    ]}
    """#.utf8)

    func testParseKeepsTextModelsFreeFirst() throws {
        let models = try ModelCatalog.parse(json)
        XCTAssertEqual(models.map { $0.id }, ["openrouter/free", "google/gemma-4-31b-it:free", "openai/gpt-big"])
        XCTAssertEqual(models.map { $0.isFree }, [true, true, false])
        XCTAssertEqual(models[1].contextLength, 262144)
        XCTAssertThrowsError(try ModelCatalog.parse(Data("oops".utf8)))
    }

    func testFilterMatchesEveryWordInNameOrID() throws {
        let models = try ModelCatalog.parse(json)
        XCTAssertEqual(ModelCatalog.filter(models, text: "", freeOnly: false).count, 3)
        XCTAssertEqual(ModelCatalog.filter(models, text: "", freeOnly: true).count, 2)
        XCTAssertEqual(ModelCatalog.filter(models, text: "GEMMA 31b", freeOnly: false).map { $0.id }, ["google/gemma-4-31b-it:free"])
        XCTAssertEqual(ModelCatalog.filter(models, text: "gpt", freeOnly: true), [])
        XCTAssertEqual(ModelCatalog.filter(models, text: "openai/", freeOnly: false).map { $0.id }, ["openai/gpt-big"])
        XCTAssertEqual(ModelCatalog.filter(models, text: "gemma gpt", freeOnly: false), [])
    }
}
