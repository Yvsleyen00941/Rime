import Foundation
import os

/// Talks to Google's Gemini API with the reader's own key. Nothing is stored at Google: every request says so,
/// and carries everything the answer needs.
enum Gemini {
    /// Models with a free tier, quickest first, each with as little thinking as it allows: in a margin, an answer now
    /// beats a deeper one later. When one is busy, used up or slow to start, the next gets the question too.
    static let models = [(name: "gemini-3.5-flash-lite", thinking: "minimal"), (name: "gemini-4-hydrogen", thinking: "low"), (name: "gemini-3.8-flash", thinking: "low")]
    /// How long a model may stay silent before the next one gets the question as well.
    private static let patience = Duration.seconds(2.5)
    /// And how long all of them together. Google sometimes accepts a question and then says nothing for minutes.
    static var limit = Duration.seconds(30)
    /// Which model answered and how quickly. Never the question, the PDF or the key.
    private static let log = Logger(subsystem: "com.yorben.Rime", category: "ask")

    enum Part {
        case text(String)
        case jpeg(Data)

        fileprivate var json: [String: Any] {
            switch self {
            case .text(let text): ["type": "text", "text": text]
            case .jpeg(let data): ["type": "image", "data": data.base64EncodedString(), "mime_type": "image/jpeg"]
            }
        }
    }

    enum Failure: LocalizedError, Equatable {
        case badKey, busy, usedUpToday, offline, refused, unavailable

        var errorDescription: String? {
            switch self {
            case .badKey: "Google didn’t accept this key."
            case .busy: "Gemini’s free limit is reached. Try again in a minute."
            case .usedUpToday: "Today’s free questions are used up."
            case .offline: "You’re offline."
            case .refused: "Gemini won’t answer this one."
            case .unavailable: "Gemini isn’t available right now."
            }
        }

        /// Worth asking the next model.
        fileprivate var isTemporary: Bool { self == .busy || self == .usedUpToday || self == .unavailable }
    }

    static var session = URLSession(configuration: configuration)

    static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.waitsForConnectivity = false
        return configuration
    }

    private static let base = URL(string: "https://generativelanguage.googleapis.com/v1beta/")!

    /// Checks a key without using any of its free questions.
    static func check(_ key: String) async throws {
        var request = URLRequest(url: base.appending(path: "models").appending(queryItems: [URLQueryItem(name: "pageSize", value: "1")]))
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw failure(status: status, body: data) }
        } catch {
            throw plain(error)
        }
    }

    /// The answer, in pieces as Gemini writes it. The first model to write something gives the whole answer.
    static func answer(key: String, instructions: String, parts: [Part]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await race(key: key, instructions: instructions, parts: parts) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Remembers which model wrote first.
    private actor Winner {
        private(set) var model: Int?

        func claim(_ candidate: Int) -> Bool {
            if model == nil { model = candidate }
            return model == candidate
        }
    }

    private enum Event {
        case finished(Int), failed(Int, Error), silent(Int), tooLate
    }

    private static func race(key: String, instructions: String, parts: [Part], yield: @escaping @Sendable (String) -> Void) async throws {
        let winner = Winner()
        try await withThrowingTaskGroup(of: Event.self) { group in
            defer { group.cancelAll() }
            var asked = 0, running = 0
            var first: Failure?

            func askNext() {
                guard asked < models.count else { return }
                let index = asked, model = models[index]
                asked += 1
                running += 1
                group.addTask {
                    do {
                        try await stream(model: model.name, thinking: model.thinking, key: key, instructions: instructions, parts: parts) { piece in
                            guard await winner.claim(index) else { throw CancellationError() }
                            yield(piece)
                        }
                        return .finished(index)
                    } catch {
                        return .failed(index, error)
                    }
                }
                group.addTask {
                    try? await Task.sleep(for: patience)
                    return .silent(index)
                }
            }

            askNext()
            group.addTask {
                try? await Task.sleep(for: limit)
                return .tooLate
            }
            while let event = try await group.next() {
                try Task.checkCancellation()
                let writing = await winner.model
                switch event {
                case .finished(let index):
                    if index == writing { return }
                case .silent(let index):
                    if writing == nil, index == asked - 1 { askNext() }
                case .tooLate:
                    if writing == nil { throw first ?? .unavailable }
                case .failed(let index, let error):
                    running -= 1
                    if index == writing { throw error }
                    guard writing == nil else { continue }
                    guard let failure = error as? Failure, failure.isTemporary else { throw error }
                    first = first ?? failure
                    if index == asked - 1 { askNext() }
                    if running == 0 { throw first ?? failure }
                }
            }
        }
    }

    private struct BrokenOff: LocalizedError {
        var errorDescription: String? { "The answer broke off." }
    }

    private static func stream(model: String, thinking: String, key: String, instructions: String, parts: [Part], yield: (String) async throws -> Void) async throws {
        var request = URLRequest(url: base.appending(path: "interactions").appending(queryItems: [URLQueryItem(name: "alt", value: "sse")]))
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2026-05-20", forHTTPHeaderField: "Api-Revision")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "store": false,
            "stream": true,
            "system_instruction": instructions,
            "input": parts.map(\.json),
            // The limit counts thinking too, so it's roomy.
            "generation_config": ["thinking_level": thinking, "max_output_tokens": 8192],
        ] as [String: Any])

        let start = ContinuousClock.now, size = (request.httpBody?.count ?? 0) / 1000
        func note(_ what: String) {
            let seconds = (ContinuousClock.now - start) / .seconds(1)
            log.notice("\(model, privacy: .public): \(what, privacy: .public) after \(seconds, format: .fixed(precision: 2), privacy: .public) s (\(size, privacy: .public) kB sent)")
        }

        var wrote = false
        do {
            let (bytes, response) = try await session.bytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                var body = Data()
                for try await byte in bytes where body.count < 20_000 { body.append(byte) }
                throw failure(status: status, body: body)
            }
            for try await line in bytes.lines {
                guard line.hasPrefix("data:") else { continue }
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { break }
                guard let event = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { continue }
                if event["error"] != nil { throw failure(status: 0, body: Data(payload.utf8)) }
                let text = text(in: event)
                if !text.isEmpty {
                    if !wrote { note("first words") }
                    wrote = true
                    try await yield(text)
                }
            }
            if !wrote { throw Failure.unavailable }
            note("done")
        } catch {
            let error = plain(error)
            note(error is CancellationError ? "stopped" : "failed, \(error.localizedDescription)")
            // Once part of an answer is on screen, starting over with another model would write it twice.
            if wrote, !(error is CancellationError) { throw BrokenOff() }
            throw error
        }
    }

    /// The answer's text in a stream event. Thoughts and bookkeeping come through the same stream and are skipped.
    private static func text(in event: [String: Any]) -> String {
        if let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text" {
            return delta["text"] as? String ?? ""
        }
        if let step = event["step"] as? [String: Any], step["type"] as? String == "model_output",
           event["event_type"] as? String == "step.start" {
            let content = step["content"] as? [[String: Any]] ?? []
            return content.compactMap { $0["text"] as? String }.joined()
        }
        return ""
    }

    /// Google describes errors in two shapes: `code` is a word in the newer one and a number in the older one.
    private static func failure(status: Int, body: Data) -> Failure {
        var json = try? JSONSerialization.jsonObject(with: body)
        if let list = json as? [Any] { json = list.first }
        let error = (json as? [String: Any])?["error"] as? [String: Any] ?? [:]
        let code = (error["code"] as? String ?? error["status"] as? String ?? "").lowercased()
        let status = status == 0 ? (error["code"] as? Int ?? 0) : status
        let reasons = (error["details"] as? [[String: Any]] ?? []).compactMap { $0["reason"] as? String }
        let message = (error["message"] as? String ?? "").lowercased()

        if ["safety", "recitation", "language", "prohibited_content", "spii", "blocklist", "content_blocked"].contains(code) { return .refused }
        if status == 401 || status == 403 || ["authentication", "permission_denied"].contains(code)
            || reasons.contains("API_KEY_INVALID") || message.contains("api key") { return .badKey }
        if code == "quota_exceeded" || message.contains("per day") { return .usedUpToday }
        if status == 429 || ["rate_limit_exceeded", "too_many_requests", "resource_exhausted"].contains(code) { return .busy }
        return .unavailable
    }

    private static func plain(_ error: Error) -> Error {
        guard let error = error as? URLError else { return error }
        switch error.code {
        case .cancelled: return CancellationError()
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed, .dataNotAllowed: return Failure.offline
        default: return Failure.unavailable
        }
    }
}
