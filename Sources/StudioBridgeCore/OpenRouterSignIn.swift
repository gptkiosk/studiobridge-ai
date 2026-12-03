import CryptoKit
import Foundation
import Network

/// OpenRouter's sign-in flow (OAuth with PKCE), as described at
/// https://openrouter.ai/docs/use-cases/oauth-pkce .
///
/// The user signs in on openrouter.ai in their own browser and approves a key for this app. The
/// browser is then sent back to a short-lived listener on this Mac with a one-time code, which
/// is exchanged for the key. The app never sees the user's OpenRouter password.
public enum OpenRouterSignIn {
    static let exchangeEndpoint = URL(string: "https://openrouter.ai/api/v1/auth/keys")!
    static let callbackPath = "/callback"

    /// A fresh random secret. It stays in memory and is never put in a URL.
    public static func makeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            bytes = (0..<32).map { _ in UInt8.random(in: 0...255) }
        }
        return base64URL(Data(bytes))
    }

    /// base64url(SHA-256(verifier)), without padding.
    public static func challenge(for verifier: String) -> String {
        return base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The page to open in the browser.
    public static func authorizationURL(port: UInt16, challenge: String, state: String) -> URL {
        var components = URLComponents(string: "https://openrouter.ai/auth")!
        components.queryItems = [
            URLQueryItem(name: "callback_url", value: "http://localhost:\(port)\(callbackPath)"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "key_label", value: "StudioBridge AI"),
        ]
        return components.url!
    }

    /// Reads the code out of the browser's request, e.g. `GET /callback?code=abc&state=xyz HTTP/1.1`.
    /// Returns nil for anything that is not our callback or whose state does not match.
    public static func code(fromRequest request: String, expectedState: String) -> String? {
        let parts = request.components(separatedBy: "\r\n").first?.split(separator: " ") ?? []
        guard parts.count >= 2, parts[0] == "GET",
              let components = URLComponents(string: "http://localhost" + parts[1]),
              components.path == callbackPath else { return nil }
        let items = components.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == expectedState,
              let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else { return nil }
        return code
    }

    public static func exchangeRequest(code: String, verifier: String) -> URLRequest {
        var request = URLRequest(url: exchangeEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "code": code,
            "code_verifier": verifier,
            "code_challenge_method": "S256",
        ])
        return request
    }

    public static func key(from data: Data, status: Int) throws -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status == 200, let key = json?["key"] as? String, !key.isEmpty { return key }
        if status == 403 { throw ServiceError("OpenRouter did not accept the sign-in, or it took longer than ten minutes. Try again.") }
        throw ServiceError("OpenRouter could not create a key (code \(status)). Try again, or paste a key instead.")
    }
}

/// Listens once on this Mac for the browser coming back from OpenRouter.
/// Only connections from this Mac are accepted, and it shuts itself down after one valid
/// callback, on cancel, or after the timeout.
public final class LoopbackCallbackServer {
    private var listener: NWListener?
    private let state: String
    private var finished = false
    private var onCode: ((String?) -> Void)?

    public init(state: String) {
        self.state = state
    }

    /// Starts listening. `ready` gets the port (or nil if no port could be opened); `completion`
    /// gets the code, or nil on timeout. Both are called on the main thread.
    public func start(timeout: TimeInterval = 300, ready: @escaping (UInt16?) -> Void, completion: @escaping (String?) -> Void) {
        onCode = completion
        let parameters = NWParameters.tcp
        parameters.acceptLocalOnly = true
        parameters.requiredInterfaceType = .loopback
        guard let listener = try? NWListener(using: parameters) else {
            ready(nil)
            return
        }
        self.listener = listener
        var announced = false
        listener.stateUpdateHandler = { [weak self] newState in
            switch newState {
            case .ready:
                if !announced {
                    announced = true
                    ready(listener.port?.rawValue)
                }
            case .failed:
                if !announced {
                    announced = true
                    ready(nil)
                }
                self?.finish(nil)
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        listener.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            self?.finish(nil)
        }
    }

    public func cancel() {
        onCode = nil
        finish(nil)
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self = self else { return connection.cancel() }
            let request = String(data: data ?? Data(), encoding: .utf8) ?? ""
            let code = OpenRouterSignIn.code(fromRequest: request, expectedState: self.state)
            let body = code == nil
                ? "<html><body style=\"font-family:-apple-system;margin:3em\"><h2>Nothing to do here</h2></body></html>"
                : "<html><body style=\"font-family:-apple-system;margin:3em\"><h2>You are signed in</h2><p>Go back to StudioBridge AI. You can close this tab.</p></body></html>"
            let head = "HTTP/1.1 \(code == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in
                connection.cancel()
            })
            if let code = code { self.finish(code) }
        }
    }

    private func finish(_ code: String?) {
        guard !finished else { return }
        finished = true
        listener?.cancel()
        listener = nil
        let handler = onCode
        onCode = nil
        handler?(code)
    }
}
