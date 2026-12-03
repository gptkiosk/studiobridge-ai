import XCTest
@testable import StudioBridgeCore

final class OpenRouterSignInTests: XCTestCase {
    func testChallengeMatchesThePKCESpecificationExample() {
        // The worked example from RFC 7636, appendix B.
        XCTAssertEqual(
            OpenRouterSignIn.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        )
    }

    func testVerifiersAreRandomAndURLSafe() {
        let first = OpenRouterSignIn.makeVerifier(), second = OpenRouterSignIn.makeVerifier()
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.count, 43)                                  // 32 bytes, base64url, no padding
        XCTAssertNil(first.rangeOfCharacter(from: CharacterSet(charactersIn: "+/=")))
    }

    func testAuthorizationURLCarriesTheChallengeButNeverTheVerifier() throws {
        let verifier = OpenRouterSignIn.makeVerifier()
        let url = OpenRouterSignIn.authorizationURL(port: 51423, challenge: OpenRouterSignIn.challenge(for: verifier), state: "st")
        XCTAssertEqual(url.host, "openrouter.ai")
        XCTAssertEqual(url.path, "/auth")
        XCTAssertFalse(url.absoluteString.contains(verifier))
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertTrue(items.contains(URLQueryItem(name: "callback_url", value: "http://localhost:51423/callback")))
        XCTAssertTrue(items.contains(URLQueryItem(name: "code_challenge_method", value: "S256")))
        XCTAssertTrue(items.contains(URLQueryItem(name: "state", value: "st")))
    }

    func testOnlyOurCallbackWithTheRightStateYieldsACode() {
        func code(_ line: String) -> String? {
            return OpenRouterSignIn.code(fromRequest: line + " HTTP/1.1\r\nHost: localhost\r\n\r\n", expectedState: "good")
        }
        XCTAssertEqual(code("GET /callback?code=abc123&state=good"), "abc123")
        XCTAssertNil(code("GET /callback?code=abc123&state=evil"))
        XCTAssertNil(code("GET /callback?code=abc123"))
        XCTAssertNil(code("GET /callback?state=good"))
        XCTAssertNil(code("GET /favicon.ico"))
        XCTAssertNil(code("POST /callback?code=abc123&state=good"))
        XCTAssertNil(OpenRouterSignIn.code(fromRequest: "", expectedState: "good"))
    }

    func testExchangeRequestAndReply() throws {
        let request = OpenRouterSignIn.exchangeRequest(code: "c", verifier: "v")
        XCTAssertEqual(request.url?.absoluteString, "https://openrouter.ai/api/v1/auth/keys")
        XCTAssertEqual(request.httpMethod, "POST")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
        XCTAssertEqual(body, ["code": "c", "code_verifier": "v", "code_challenge_method": "S256"])
        XCTAssertEqual(try OpenRouterSignIn.key(from: Data(#"{"key":"test-key"}"#.utf8), status: 200), "test-key")
        XCTAssertThrowsError(try OpenRouterSignIn.key(from: Data(#"{"error":"x"}"#.utf8), status: 403))
        XCTAssertThrowsError(try OpenRouterSignIn.key(from: Data("{}".utf8), status: 200))
    }

    /// The real listener, driven the way a browser would drive it.
    func testLoopbackServerHandsBackTheCodeOnce() throws {
        let server = LoopbackCallbackServer(state: "good")
        let gotPort = expectation(description: "listening")
        let gotCode = expectation(description: "code")
        var port: UInt16?
        var received: String?
        server.start(timeout: 10, ready: { port = $0; gotPort.fulfill() }, completion: { received = $0; gotCode.fulfill() })
        wait(for: [gotPort], timeout: 5)
        let listening = try XCTUnwrap(port)

        func get(_ path: String) -> (Int, String) {
            let done = expectation(description: path)
            var result = (0, "")
            URLSession(configuration: .ephemeral).dataTask(with: URL(string: "http://localhost:\(listening)\(path)")!) { data, response, _ in
                result = ((response as? HTTPURLResponse)?.statusCode ?? 0, String(data: data ?? Data(), encoding: .utf8) ?? "")
                done.fulfill()
            }.resume()
            wait(for: [done], timeout: 5)
            return result
        }

        XCTAssertEqual(get("/favicon.ico").0, 404)
        XCTAssertEqual(get("/callback?code=stolen&state=evil").0, 404)
        XCTAssertNil(received)
        let page = get("/callback?code=abc123&state=good")
        XCTAssertEqual(page.0, 200)
        XCTAssertTrue(page.1.contains("You are signed in"))
        wait(for: [gotCode], timeout: 5)
        XCTAssertEqual(received, "abc123")
    }
}
