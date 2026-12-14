#if DEBUG
import Foundation

/// Debug builds only. Stands in for Google while testing, so no key is needed and nothing goes over the network.
final class FakeGemini: URLProtocol {
    /// From now on every question gets a make-believe answer.
    static func takeOver() {
        let configuration = Gemini.configuration
        configuration.protocolClasses = [FakeGemini.self]
        Gemini.session = URLSession(configuration: configuration)
    }

    struct Request {
        var model = "", thinking = "", store: Bool?, parts = 0, bytes = 0, hasPicture = false, keyInHeader = false, keyInURL = false
        var text = "", instructions = "", pageMarks = 0
    }

    static var last = Request()
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { stopped = true }

    override func startLoading() {
        let key = request.value(forHTTPHeaderField: "x-goog-api-key")
        guard request.httpMethod == "POST" else {
            if key == "made-up-key" { return reply(200, #"{"models":[]}"#) }
            return reply(400, #"{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT","details":[{"reason":"API_KEY_INVALID"}]}}"#)
        }
        let body = Self.body(of: request)
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let input = json["input"] as? [[String: Any]] ?? []
        var sent = Request()
        sent.model = json["model"] as? String ?? ""
        sent.thinking = (json["generation_config"] as? [String: Any])?["thinking_level"] as? String ?? ""
        sent.store = json["store"] as? Bool
        sent.parts = input.count
        sent.bytes = body.count
        sent.hasPicture = input.contains { $0["type"] as? String == "image" }
        sent.keyInHeader = key != nil
        sent.keyInURL = request.url?.absoluteString.contains("key") ?? false
        sent.text = input.compactMap { $0["text"] as? String }.joined(separator: "\n")
        sent.instructions = json["system_instruction"] as? String ?? ""
        sent.pageMarks = sent.text.components(separatedBy: "[Page ").count - 1
        Self.last = sent
        let question = input.last?["text"] as? String ?? ""

        func error(_ status: Int, _ code: String) { reply(status, "{\"error\":{\"code\":\"\(code)\",\"message\":\"No.\"}}") }
        if question.contains("all busy") || question.contains("first model busy") && sent.model == Gemini.models[0].name { return error(429, "rate_limit_exceeded") }
        if question.contains("first model silent") && sent.model == Gemini.models[0].name { return }   // never answers
        if question.contains("all silent") { return }
        if question.contains("bad key") { return error(401, "authentication") }
        if question.contains("offline") { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        if question.contains("refused") { return stream([#"{"event_type":"error","error":{"code":"safety","message":"No."}}"#]) }
        if question.contains("empty") { return stream([#"{"event_type":"interaction.completed","interaction":{"status":"completed"}}"#]) }
        if question.contains("breaks off") {
            return stream(["SOURCE none\nWater is heaviest at ", "about 4 °C, so"].map(Self.delta) + [#"{"event_type":"error","error":{"code":"api_error","message":"No."}}"#])
        }
        let answer = if question.contains("long list") {
            "SOURCE none\nThese are the main points:\n" + (1...24).map { "- Point \($0): something about **this** that takes a little while to read" }.joined(separator: "\n")
        } else if question.contains("rime") {
            "SOURCE 2 | Rime forms differently. In freezing fog the droplets are supercooled\nRime is the white ice that builds up when **supercooled** fog droplets freeze the moment they touch something cold. The wind keeps bringing new droplets, so it grows into the wind."
        } else if question.contains("4 °C, and not") {
            "Two effects compete. Cooling packs the molecules closer, but near freezing the hydrogen bonds start building an open lattice that pushes them apart. At about 4 °C the two balance out, and water is at its densest."
        } else if question.contains("simpler words") {
            "Turning water into vapour costs a lot of energy. That energy isn’t lost: it hides in the vapour. When the vapour turns back into drops inside a cloud, all that heat comes out again, and it’s strong enough to drive a storm."
        } else if question.contains("tax") {
            "SOURCE 4 | The less elastic side of the market carries most of the tax\nWhoever reacts least to a price change. If buyers need the product anyway, like petrol, they pay most of the tax. If they can easily switch, most of it falls on the sellers."
        } else {
            "SOURCE 1 | “Liquid water is in fact densest at about 4 °C. As a lake cools in autumn, water at 4 °C sinks to the bottom,”\nWater is heaviest at about 4 °C. As a lake cools, that water sinks and the colder, lighter water stays on top, so the surface reaches 0 °C first. The ice then floats there and insulates everything below it."
        }
        var events = [#"{"event_type":"interaction.created","interaction":{"id":"x"}}"#, #"{"index":0,"step":{"type":"thought"},"event_type":"step.start"}"#,
                      #"{"index":0,"delta":{"signature":"abc","type":"thought_signature"},"event_type":"step.delta"}"#, #"{"index":1,"step":{"type":"model_output"},"event_type":"step.start"}"#]
        var rest = Substring(answer)
        while !rest.isEmpty {
            events.append(Self.delta(String(rest.prefix(40))))
            rest = rest.dropFirst(40)
        }
        stream(events + [#"{"event_type":"interaction.completed","interaction":{"status":"completed"}}"#])
    }

    private static func delta(_ text: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["event_type": "step.delta", "index": 1, "delta": ["type": "text", "text": text]])
        return String(decoding: data, as: UTF8.self)
    }

    private func reply(_ status: Int, _ body: String) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func stream(_ events: [String]) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!, cacheStoragePolicy: .notAllowed)
        Thread.sleep(forTimeInterval: 0.5)
        for event in events where !stopped {
            client?.urlProtocol(self, didLoad: Data("data: \(event)\n\n".utf8))
            Thread.sleep(forTimeInterval: 0.03)
        }
        guard !stopped else { return }
        client?.urlProtocol(self, didLoad: Data("event: done\ndata: [DONE]\n\n".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(contentsOf: buffer[0..<count]) }
        return data
    }
}
#endif
