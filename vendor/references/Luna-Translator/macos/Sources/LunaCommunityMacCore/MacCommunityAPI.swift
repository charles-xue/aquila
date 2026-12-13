import Foundation

private final class MacWorkspaceRedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        // Require explicit user input before sending workspace credentials to another endpoint.
        nil
    }
}

public enum MacEndpointValidator {
    private static let loopbackHosts: Set<String> = ["localhost", "127.0.0.1", "::1"]

    /// Validates a self-hosted workspace base URL.
    /// Allows `https://` for any host and `http://` exclusively for local loopback hosts
    /// (`localhost`, `127.0.0.1`, `[::1]`) so local Docker Compose works out of the box.
    public static func validate(_ address: String) throws -> URL {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed),
              let scheme = parts.scheme?.lowercased(),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              let url = parts.url else {
            throw MacCommunityError.invalidAddress
        }
        let normalizedHost = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let isLoopback = loopbackHosts.contains(normalizedHost)
        guard scheme == "https" || (scheme == "http" && isLoopback) else {
            throw MacCommunityError.invalidAddress
        }
        return url
    }

    public static func webSocketURL(for base: URL) throws -> URL {
        let endpoint = base.appending(path: "ws/translate")
        guard var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw MacCommunityError.invalidAddress
        }
        parts.scheme = parts.scheme?.lowercased() == "https" ? "wss" : "ws"
        guard let url = parts.url else { throw MacCommunityError.invalidAddress }
        return url
    }
}

public struct MacStartFrame: Encodable, Sendable {
    public let type = "start"
    public let sessionId: String
    public let ticket: String
    public let provider: String
    public let sourceLanguage: String
    public let targetLanguages: [String]

    public init(
        sessionId: String,
        ticket: String,
        provider: String,
        sourceLanguage: String,
        targetLanguages: [String]
    ) {
        self.sessionId = sessionId
        self.ticket = ticket
        self.provider = provider
        self.sourceLanguage = sourceLanguage
        self.targetLanguages = targetLanguages
    }
}

public struct MacCommunityAPI: Sendable {
    private struct LoginResponse: Decodable { let accessToken: String }
    private struct ProblemResponse: Decodable { let error: String }

    public let base: URL
    private let network: URLSession

    public init(address: String) throws {
        let url = try MacEndpointValidator.validate(address)
        self.base = url
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.httpShouldSetCookies = false
        self.network = URLSession(configuration: config, delegate: MacWorkspaceRedirectPolicy(), delegateQueue: nil)
    }

    public func close() {
        network.invalidateAndCancel()
    }

    public func connect(password: String) async throws -> (MacWorkspaceConfig, String) {
        let config: MacWorkspaceConfig = try await request("api/config")
        guard config.community == true, config.eventSchemaVersion == 1 else {
            throw MacCommunityError.incompatibleServer
        }
        let login: LoginResponse = try await request("api/community/login", fields: ["password": password])
        return (config, login.accessToken)
    }

    public func prepare(provider: String, token: String) async throws -> MacStreamTicket {
        let ticket: MacStreamTicket = try await request(
            "api/consumer/ws/session",
            fields: ["provider": provider],
            token: token
        )
        guard ticket.eventSchemaVersion == 1, ticket.provider == provider else {
            throw MacCommunityError.incompatibleServer
        }
        return ticket
    }

    public func stream() throws -> URLSessionWebSocketTask {
        let url = try MacEndpointValidator.webSocketURL(for: base)
        let socket = network.webSocketTask(with: url)
        socket.maximumMessageSize = 1 << 20
        socket.resume()
        return socket
    }

    public static func sendJSON(_ value: some Encodable, through socket: URLSessionWebSocketTask) async throws {
        let data = try JSONEncoder().encode(value)
        try await socket.send(.string(String(decoding: data, as: UTF8.self)))
    }

    public static func nextEvent(from socket: URLSessionWebSocketTask) async throws -> MacStreamEvent {
        let data: Data
        switch try await socket.receive() {
        case .string(let text):
            data = Data(text.utf8)
        case .data(let bytes):
            data = bytes
        @unknown default:
            throw MacCommunityError.invalidResponse
        }
        return try JSONDecoder().decode(MacStreamEvent.self, from: data)
    }

    private func request<T: Decodable>(
        _ path: String,
        fields: [String: String]? = nil,
        token: String? = nil
    ) async throws -> T {
        var req = URLRequest(url: base.appending(path: path))
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let fields {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(fields)
        }
        let (data, response) = try await network.data(for: req)
        let decoder = JSONDecoder()
        guard let http = response as? HTTPURLResponse else {
            throw MacCommunityError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            if let problem = try? decoder.decode(ProblemResponse.self, from: data) {
                throw MacCommunityError.server(problem.error)
            }
            throw MacCommunityError.invalidResponse
        }
        return try decoder.decode(T.self, from: data)
    }
}

public struct MacSmokeResult: Encodable, Sendable {
    public let ok: Bool
    public let baseURL: String
    public let provider: String
    public let sourceLanguage: String
    public let targetLanguage: String
    public let original: String
    public let translation: String
    public let audioSampleRate: Int?
    public let receivedAudioChunks: Int
}

public enum MacSmokeRunner {
    /// Runs a headless end-to-end simulation session against a self-hosted community Go backend.
    public static func run(address: String, password: String) async throws -> MacSmokeResult {
        let api = try MacCommunityAPI(address: address)
        defer { api.close() }
        let (config, token) = try await api.connect(password: password)
        guard config.readyProviders.contains(where: { $0.id == "demo" }) else {
            throw MacCommunityError.server("demo provider is not enabled on this workspace")
        }
        let pair = config.initialLanguagePair()
        guard !pair.source.isEmpty, !pair.target.isEmpty else {
            throw MacCommunityError.incompatibleServer
        }
        let ticket = try await api.prepare(provider: "demo", token: token)
        let socket = try api.stream()
        defer { socket.cancel(with: .normalClosure, reason: nil) }

        let startFrame = MacStartFrame(
            sessionId: ticket.sessionId,
            ticket: ticket.ticket,
            provider: "demo",
            sourceLanguage: pair.source,
            targetLanguages: [pair.target]
        )
        try await MacCommunityAPI.sendJSON(startFrame, through: socket)
        let started = try await MacCommunityAPI.nextEvent(from: socket)
        if started.type == "error" {
            throw MacCommunityError.server(started.error ?? "session start failed")
        }
        guard started.type == "session_started" else {
            throw MacCommunityError.invalidResponse
        }

        let silence = Data(repeating: 0, count: 3200)
        for _ in 0..<12 {
            try await socket.send(.data(silence))
            try await Task.sleep(for: .milliseconds(50))
        }
        try await MacCommunityAPI.sendJSON(["type": "stop"], through: socket)

        var captions = MacCaptionState()
        while true {
            let event = try await MacCommunityAPI.nextEvent(from: socket)
            switch try captions.apply(event) {
            case .none, .playAudio:
                continue
            case .finished:
                return MacSmokeResult(
                    ok: !captions.original.isEmpty && !captions.translation.isEmpty && captions.receivedAudioChunks > 0,
                    baseURL: api.base.absoluteString,
                    provider: "demo",
                    sourceLanguage: pair.source,
                    targetLanguage: pair.target,
                    original: captions.original,
                    translation: captions.translation,
                    audioSampleRate: captions.audioSampleRate,
                    receivedAudioChunks: captions.receivedAudioChunks
                )
            case .error(let msg):
                throw MacCommunityError.server(msg)
            }
        }
    }
}
