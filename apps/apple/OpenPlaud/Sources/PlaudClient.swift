import AuthenticationServices
import CryptoKit
import Foundation
import Network
import UIKit

/// Połączenie z kontem PLAUD (OAuth 2.0 + PKCE, ten sam przepływ co oficjalny Plaud CLI — test T1).
/// Ryzyko R1: API nie jest oficjalnie przeznaczone dla aplikacji firm trzecich.
@MainActor
final class PlaudClient: NSObject, ObservableObject {
    static let shared = PlaudClient()

    private let clientID = "client_f9e0b214-c11f-434b-8b95-c4497d1feb81"
    private let redirectURI = "http://localhost:8199/auth/callback"
    private let port: UInt16 = 8199
    private let authURL = "https://web.plaud.ai/platform/oauth"
    private let tokenURL = "https://platform.plaud.ai/developer/api/oauth/third-party/access-token"
    private let refreshURL = "https://platform.plaud.ai/developer/api/oauth/third-party/access-token/refresh"
    private let api = "https://platform.plaud.ai/developer/api"
    static let userAgent = "openPlaud/0.1 (iOS)"

    @Published private(set) var isConnected = Keychain.get("plaud.tokens") != nil

    private var session: ASWebAuthenticationSession?
    private let catcher = LoopbackCatcher()

    struct Tokens: Codable {
        var access: String
        var refresh: String?
        var expiresAt: Date?
    }

    struct RemoteFile {
        let id: String
        let name: String
        let startAt: Date
        let durationSeconds: Double
    }

    enum PlaudError: LocalizedError {
        case notConnected, authDenied(String), stateMismatch, cannotStartAuth, http(Int, String), badResponse, noAudio
        var errorDescription: String? {
            switch self {
            case .notConnected: return "Brak połączenia z PLAUD. Połącz konto w Ustawieniach."
            case .authDenied(let e): return "Logowanie do PLAUD nieudane: \(e)"
            case .stateMismatch: return "Błąd bezpieczeństwa logowania (state). Spróbuj ponownie."
            case .cannotStartAuth: return "Nie udało się otworzyć okna logowania PLAUD."
            case .http(let code, let body): return "PLAUD odpowiedział błędem \(code): \(body.prefix(200))"
            case .badResponse: return "Nieoczekiwana odpowiedź PLAUD."
            case .noAudio: return "To nagranie nie ma pliku audio w PLAUD."
            }
        }
    }

    // MARK: - Logowanie

    func connect() async throws {
        let verifier = Self.b64url(Data((0..<32).map { _ in UInt8.random(in: 0...255) }))
        let challenge = Self.b64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Self.b64url(Data((0..<16).map { _ in UInt8.random(in: 0...255) }))

        var comps = URLComponents(string: authURL)!
        comps.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: redirectURI),
            .init(name: "response_type", value: "code"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
        ]
        let url = comps.url!

        let code: String = try await withCheckedThrowingContinuation { cont in
            var finished = false
            let finish: (Result<String, Error>) -> Void = { [weak self] result in
                guard !finished else { return }
                finished = true
                self?.catcher.stop()
                self?.session?.cancel()
                self?.session = nil
                cont.resume(with: result)
            }
            do {
                try catcher.start(port: port) { result in
                    switch result {
                    case .success(let pair):
                        finish(pair.state == state ? .success(pair.code) : .failure(PlaudError.stateMismatch))
                    case .failure(let error):
                        finish(.failure(error))
                    }
                }
            } catch {
                finish(.failure(error))
                return
            }
            // Strona PLAUD przekierowuje na http://localhost:8199 — odbiera to LoopbackCatcher w aplikacji.
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: "openplaud") { _, error in
                if let error { finish(.failure(error)) }
            }
            s.presentationContextProvider = self
            s.prefersEphemeralWebBrowserSession = false
            session = s
            if !s.start() { finish(.failure(PlaudError.cannotStartAuth)) }
        }

        let basic = Data("\(clientID):".utf8).base64EncodedString()
        let json = try await postForm(tokenURL,
                                      fields: ["code": code, "redirect_uri": redirectURI, "code_verifier": verifier, "state": state],
                                      headers: ["Authorization": "Basic \(basic)"])
        try save(tokens: Self.tokens(from: json, fallbackRefresh: nil))
    }

    func disconnect() {
        Keychain.set(nil, for: "plaud.tokens")
        isConnected = false
    }

    // MARK: - API

    func listFiles(page: Int = 1, pageSize: Int = 50) async throws -> [RemoteFile] {
        let json = try await get("/open/third-party/files/?page=\(page)&page_size=\(pageSize)")
        guard let items = json["data"] as? [[String: Any]] else { throw PlaudError.badResponse }
        return items.compactMap(Self.remoteFile)
    }

    /// Pobiera oryginalne audio (Ogg/Opus) nagrania do pliku tymczasowego.
    func downloadAudio(fileID: String) async throws -> URL {
        let detail = try await get("/open/third-party/files/\(fileID)")
        guard let link = detail["presigned_url"] as? String, let url = URL(string: link) else { throw PlaudError.noAudio }
        var req = URLRequest(url: url)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (tmp, resp) = try await URLSession.shared.download(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw PlaudError.http((resp as? HTTPURLResponse)?.statusCode ?? 0, "audio") }
        let ext = url.pathExtension.isEmpty ? "ogg" : url.pathExtension
        let dest = Storage.tempDir.appendingPathComponent("\(fileID).\(ext)")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    // MARK: - Tokeny

    private func accessToken() async throws -> String {
        guard let raw = Keychain.get("plaud.tokens"),
              var tokens = try? JSONDecoder().decode(Tokens.self, from: Data(raw.utf8)) else {
            isConnected = false
            throw PlaudError.notConnected
        }
        if let exp = tokens.expiresAt, exp.timeIntervalSinceNow < 60 {
            guard let refresh = tokens.refresh else { disconnect(); throw PlaudError.notConnected }
            do {
                let json = try await postForm(refreshURL, fields: ["refresh_token": refresh], headers: [:])
                tokens = try Self.tokens(from: json, fallbackRefresh: refresh)
                try save(tokens: tokens)
            } catch {
                disconnect()
                throw PlaudError.notConnected
            }
        }
        return tokens.access
    }

    private func save(tokens: Tokens) throws {
        let data = try JSONEncoder().encode(tokens)
        Keychain.set(String(data: data, encoding: .utf8), for: "plaud.tokens")
        isConnected = true
    }

    private static func tokens(from json: [String: Any], fallbackRefresh: String?) throws -> Tokens {
        guard let access = json["access_token"] as? String else { throw PlaudError.badResponse }
        let exp = (json["expires_in"] as? Double).map { Date().addingTimeInterval($0) }
        return Tokens(access: access, refresh: (json["refresh_token"] as? String) ?? fallbackRefresh, expiresAt: exp)
    }

    // MARK: - HTTP

    private func get(_ path: String) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: api + path)!)
        req.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        return try await send(req)
    }

    private func postForm(_ url: String, fields: [String: String], headers: [String: String]) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        var comps = URLComponents()
        comps.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
        return try await send(req)
    }

    private func send(_ req: URLRequest) async throws -> [String: Any] {
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw PlaudError.http(code, String(data: data, encoding: .utf8) ?? "")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw PlaudError.badResponse }
        return json
    }

    // MARK: - Pomocnicze

    private static func remoteFile(_ item: [String: Any]) -> RemoteFile? {
        guard let id = item["id"] as? String else { return nil }
        let name = (item["name"] as? String) ?? "Nagranie PLAUD"
        let dateString = (item["start_at"] as? String) ?? (item["created_at"] as? String) ?? ""
        let durationMs = (item["duration"] as? Double) ?? Double((item["duration"] as? Int) ?? 0)
        return RemoteFile(id: id, name: name, startAt: parseDate(dateString) ?? .now, durationSeconds: durationMs / 1000)
    }

    private static func parseDate(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current  // PLAUD podaje czas lokalny bez strefy
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd HH:mm:ss"] {
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return ISO8601DateFormatter().date(from: s)
    }

    static func b64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

extension PlaudClient: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first { $0.isKeyWindow } ?? ASPresentationAnchor()
        }
    }
}

/// Mini-serwer HTTP na localhost: odbiera przekierowanie z kodem autoryzacji PLAUD.
final class LoopbackCatcher {
    private var listener: NWListener?

    func start(port: UInt16, onResult: @escaping (Result<(code: String, state: String), Error>) -> Void) throws {
        stop()
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
        listener.newConnectionHandler = { conn in
            conn.start(queue: .main)
            conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                guard let data, let request = String(data: data, encoding: .utf8),
                      let firstLine = request.components(separatedBy: "\r\n").first else {
                    conn.cancel()
                    return
                }
                let parts = firstLine.split(separator: " ")
                guard parts.count >= 2,
                      let comps = URLComponents(string: "http://localhost" + parts[1]),
                      comps.path == "/auth/callback" else {
                    Self.respond(conn, status: "404 Not Found", body: "")
                    return
                }
                let items = comps.queryItems ?? []
                let value = { (name: String) in items.first { $0.name == name }?.value }
                if let code = value("code"), let state = value("state") {
                    Self.respond(conn, status: "200 OK", body: Self.page("Połączono z PLAUD. Możesz wrócić do aplikacji openPlaud."))
                    onResult(.success((code, state)))
                } else {
                    Self.respond(conn, status: "200 OK", body: Self.page("Logowanie nieudane."))
                    onResult(.failure(PlaudClient.PlaudError.authDenied(value("error") ?? "brak kodu")))
                }
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private static func page(_ text: String) -> String {
        "<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width'><body style='font-family:-apple-system;text-align:center;padding:3rem'><h2>openPlaud</h2><p>\(text)</p>"
    }

    private static func respond(_ conn: NWConnection, status: String, body: String) {
        let bytes = Data(body.utf8)
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bytes.count)\r\nConnection: close\r\n\r\n"
        conn.send(content: Data(head.utf8) + bytes, completion: .contentProcessed { _ in conn.cancel() })
    }
}
