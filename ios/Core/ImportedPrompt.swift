#if canImport(llama)
    import Foundation
    import llama

    /// llama.cpp recognizes a built-in set of chat formats. Ask it to format
    /// inert markers, then tokenize the text in each hole without special tokens.
    /// Neither a web excerpt nor a filename can inject role delimiters this way.
    struct ImportedPrompt {
        private struct Part {
            let role: String
            let tokens: [llama_token]
        }
        let model: OpaquePointer
        let vocab: OpaquePointer
        let budget: Int

        private static let unsupported = BotError(
            "The chat format in this model isn’t supported. Try another instruct model.")
        private static let tooLong = BotError(
            "This is too long for this model. Shorten your request, files or bot instructions.")

        func render(_ request: Generation) throws -> [llama_token] {
            guard let latest = request.messages.last, latest.role == .user else {
                throw BotError("Enter a message first.")
            }
            guard let template = llama_model_chat_template(model, nil) else { throw Self.unsupported }
            let system = try encode(request.instructions, special: false, limit: budget)
            let input = try encode(latest.text, special: false, limit: budget - system.count)
            let current = Part(role: "user", tokens: input)
            var history = [Part]()
            var remaining = budget - system.count - input.count
            // Prefer recent, complete turns. Never send an orphaned old answer
            // as the opening turn or silently drop the current question.
            for exchange in request.messages.dropLast().reversed().prefix(32) {
                try Task.checkCancellation()
                guard remaining > 0, let tokens = try? encode(exchange.text, special: false, limit: remaining)
                else { break }
                history.append(Part(role: exchange.role.rawValue, tokens: tokens))
                remaining -= tokens.count
            }
            while true {
                try Task.checkCancellation()
                while history.last?.role == "assistant" { history.removeLast() }
                var parts = Array(history.reversed()) + [current]
                if !system.isEmpty { parts.insert(Part(role: "system", tokens: system), at: 0) }
                do {
                    do { return try format(parts, template: template) } catch let error as BotError
                        where error == Self.unsupported && !system.isEmpty
                    {
                        // Some built-in templates have no system role. Keep the
                        // instructions in the first user turn in that case.
                        parts.removeFirst()
                        let newline = try encode("\n\n", special: false, limit: budget)
                        parts[0] = Part(role: "user", tokens: system + newline + parts[0].tokens)
                        return try format(parts, template: template)
                    }
                } catch let error as BotError where error == Self.tooLong && !history.isEmpty {
                    history.removeLast()
                }
            }
        }

        private func encode(_ text: String, special: Bool, limit: Int) throws -> [llama_token] {
            if text.isEmpty { return [] }
            guard limit > 0, text.utf8.count <= 128_000 else { throw Self.tooLong }
            var tokens = [llama_token](repeating: 0, count: limit)
            let count = llama_tokenize(
                vocab, text, Int32(text.utf8.count), &tokens, Int32(limit), false, special)
            guard count > 0, count <= limit else { throw Self.tooLong }
            return Array(tokens.prefix(Int(count)))
        }

        private func format(_ parts: [Part], template: UnsafePointer<CChar>) throws -> [llama_token] {
            var allocations = [UnsafeMutablePointer<CChar>]()
            defer { for ptr in allocations { free(ptr) } }
            func string(_ value: String) throws -> UnsafePointer<CChar> {
                guard let ptr = strdup(value) else { throw Self.unsupported }
                allocations.append(ptr)
                return UnsafePointer(ptr)
            }
            func marker(_ index: Int) -> String { "OpenBotSlot_\(index)_" }
            let messages = try parts.enumerated().map { index, part in
                llama_chat_message(role: try string(part.role), content: try string(marker(index)))
            }
            var bytes = [CChar](repeating: 0, count: 65_536)
            let length = llama_chat_apply_template(
                template, messages, messages.count, true, &bytes, Int32(bytes.count))
            guard length > 0, length <= bytes.count,
                let text = String(
                    bytes: bytes.prefix(Int(length)).map { UInt8(bitPattern: $0) }, encoding: .utf8)
            else { throw Self.unsupported }
            var tokens = [llama_token]()
            var suffix = text[...]
            for (index, part) in parts.enumerated() {
                guard let delimiter = suffix.range(of: marker(index)) else { throw Self.unsupported }
                let prefix = suffix[..<delimiter.lowerBound]
                guard !prefix.contains("OpenBotSlot_") else { throw Self.unsupported }
                tokens += try encode(String(prefix), special: true, limit: budget - tokens.count)
                guard tokens.count + part.tokens.count <= budget else { throw Self.tooLong }
                tokens += part.tokens
                suffix = suffix[delimiter.upperBound...]
            }
            guard !suffix.contains("OpenBotSlot_") else { throw Self.unsupported }
            tokens += try encode(String(suffix), special: true, limit: budget - tokens.count)
            if llama_vocab_get_add_bos(vocab) {
                let bos = llama_vocab_bos(vocab)
                guard bos >= 0, bos < llama_vocab_n_tokens(vocab) else { throw Self.unsupported }
                if tokens.first != bos { tokens.insert(bos, at: 0) }
            }
            guard !tokens.isEmpty, tokens.count <= budget else { throw Self.tooLong }
            return tokens
        }
    }
#endif
