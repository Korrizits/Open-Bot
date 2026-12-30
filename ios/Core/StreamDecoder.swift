import Foundation

// Decode SSE, NDJSON, or a plain JSON completion. Count raw bytes before
// buffering so a response without newline delimiters is bounded as well.
struct StreamDecoder {
    typealias Object = [String: Any]
    private let plain: Bool
    private let limit: Int
    private var received = 0
    private var completed = false
    private var buffer = Data()
    private var event: [String] = []
    private(set) var text = ""
    private(set) var ended = false
    private(set) var truncated = false

    init(contentType: String?, streaming: Bool, limit: Int = 8 * 1024 * 1024) {
        let type = (contentType ?? "").lowercased().split(separator: ";").first ?? ""
        plain =
            type == "application/json" || type.hasSuffix("+json")
            || (!streaming && type != "text/event-stream" && !type.contains("ndjson"))
        self.limit = limit
    }

    @discardableResult mutating func push(_ byte: UInt8) throws -> Bool {
        guard !ended else { return false }
        received += 1
        guard received <= limit else { throw BotError("The provider response was too large.") }
        if !plain && byte == 10 { return try line() }
        buffer.append(byte)
        return false
    }

    mutating func finish(requireCompletion: Bool = false) throws -> String {
        if !ended {
            if plain {
                _ = try append(buffer)
            } else {
                if !buffer.isEmpty { _ = try line() }
                if !event.isEmpty { _ = try flush() }
            }
            ended = true
        }
        if truncated {
            throw BotError("The provider stopped before finishing. Ask for a shorter reply.")
        }
        if requireCompletion && !completed {
            throw BotError("The GPT stream ended early. Review the partial reply and try again.")
        }
        guard !text.trimmed.isEmpty else {
            throw BotError("No text received. Check the API format and model ID.")
        }
        return text
    }

    private mutating func line() throws -> Bool {
        guard var value = String(data: buffer, encoding: .utf8) else {
            throw BotError("Invalid text in provider reply.")
        }
        buffer.removeAll(keepingCapacity: true)
        if value.last == "\r" { value.removeLast() }
        if value.isEmpty { return try flush() }
        if value.hasPrefix("data:") {
            event.append(String(value.dropFirst(5)).trimmed)
        } else if value.trimmed.hasPrefix("{") {
            return try append(Data(value.utf8))
        }
        return false
    }

    private mutating func flush() throws -> Bool {
        guard !event.isEmpty else { return false }
        let value = event.joined(separator: "\n")
        event.removeAll()
        if value.trimmed == "[DONE]" {
            ended = true
            return false
        }
        if value.trimmed.isEmpty { return false }
        return try append(Data(value.utf8))
    }

    private mutating func append(_ data: Data) throws -> Bool {
        guard let value = try? JSONSerialization.jsonObject(with: data) as? Object else {
            throw BotError("Invalid provider response. Check the API format.")
        }
        let type = value["type"] as? String ?? ""
        let response = value["response"] as? Object
        if Self.failed(value) || response.map(Self.failed) == true || ["response.failed", "error"].contains(type)
        {
            // Provider errors can echo a secret or prompt. Never persist them.
            throw BotError("The provider couldn’t finish. Check the input length and model settings.")
        }
        let full = response ?? value
        let incomplete = type == "response.incomplete" || full["status"] as? String == "incomplete"
        if incomplete, (full["incomplete_details"] as? Object)?["reason"] as? String == "content_filter" {
            throw BotError("The selected model declined this request.")
        }
        let stop = value["stop_reason"] as? String ?? (value["delta"] as? Object)?["stop_reason"] as? String
        var limited = incomplete || stop == "max_tokens" || stop == "model_context_window_exceeded"
            || value["done_reason"] as? String == "length"
        if type == "response.completed" {
            completed = true
            ended = true
        }
        var fragment: String?
        if type == "response.output_text.delta" || type == "response.refusal.delta" {
            fragment = value["delta"] as? String
        } else if type == "content_block_delta" {
            fragment = (value["delta"] as? Object)?["text"] as? String
        } else if type == "content_block_start" {
            fragment = (value["content_block"] as? Object)?["text"] as? String
        } else if let candidates = value["candidates"] as? [Object], let candidate = candidates.first {
            if candidate["finishReason"] as? String == "MAX_TOKENS" { limited = true }
            if let reason = candidate["finishReason"] as? String,
                ["SAFETY", "BLOCKLIST", "PROHIBITED_CONTENT", "RECITATION", "SPII"].contains(reason)
            {
                throw BotError("The selected model declined this request.")
            }
            if let content = candidate["content"] as? Object, let parts = content["parts"] as? [Object] {
                fragment = parts.compactMap { part -> String? in
                    guard part["thought"] as? Bool != true else { return nil }
                    return part["text"] as? String
                }.joined()
            }
        } else if (value["promptFeedback"] as? Object)?["blockReason"] != nil {
            throw BotError("The selected model declined this request.")
        } else if let choice = (value["choices"] as? [Object])?.first {
            if choice["finish_reason"] as? String == "length" { limited = true }
            if choice["finish_reason"] as? String == "content_filter" {
                throw BotError("The selected model declined this request.")
            }
            let body = (choice["delta"] ?? choice["message"]) as? Object
            fragment = Self.content(body?["content"]) ?? body?["refusal"] as? String
        } else if let message = value["message"] as? Object {
            fragment = message["content"] as? String
            if value["done"] as? Bool == true { ended = true }
        } else if text.isEmpty {
            if let parts = full["output"] as? [Object] {
                fragment = parts.compactMap { Self.content($0["content"]) }.joined(separator: "\n")
            } else {
                fragment = full["output_text"] as? String ?? Self.content(full["content"])
            }
        }
        // A terminal event can contain the final text. Keep that fragment and
        // reject the reply at finish(), before it can become a successful turn.
        if limited {
            truncated = true
            ended = true
        }
        guard let fragment, !fragment.isEmpty else { return false }
        guard text.utf8.count + fragment.utf8.count <= 512 * 1024 else {
            throw BotError("This reply is too large to display.")
        }
        text += fragment
        return true
    }

    private static func failed(_ value: Object) -> Bool {
        (value["error"] != nil && !(value["error"] is NSNull)) || value["status"] as? String == "failed"
    }

    private static func content(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        return (value as? [Object])?.compactMap { part in
            guard ["text", "output_text", "refusal"].contains(part["type"] as? String ?? "") else { return nil }
            return (part["text"] ?? part["refusal"]) as? String
        }.joined()
    }
}
