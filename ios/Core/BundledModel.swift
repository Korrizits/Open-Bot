#if os(iOS) && !canImport(llama)
    #error("Run ios/Scripts/prepare-model.sh before building for iPhone.")
#endif

#if canImport(llama)
    import Foundation
    import llama

    // The two pinned models use ChatML. Private imports use their own
    // recognized llama.cpp template and pass ModelFileStore verification.
    enum BundledModel {
        private static let initialized: Void = {
            // The runtime probes every GPU during registration, even if no
            // layers are offloaded. Skip that shader compilation on a CPU
            // session, including when the app starts on a fresh install.
            setenv("GGML_METAL_DEVICES", "0", 1)
            llama_log_set({ _, _, _ in }, nil)
            llama_backend_init()
        }()

        private static let capacity = 4096
        private static let answerLimit = 512
        private static let batchSize = 128

        private static func prompt(_ generation: Generation, vocab: OpaquePointer) throws -> [llama_token] {
            // Qwen2.5 Instruct uses ChatML. Prevent file and message text from
            // introducing tokenizer control tokens into the chat template.
            func section(_ role: String, _ text: String) -> String {
                let value = text.replacingOccurrences(of: "<|", with: "<\u{200B}|")
                return "<|im_start|>\(role)\n\(value)<|im_end|>\n"
            }

            func encode(_ text: String, limit: Int) -> [llama_token]? {
                guard limit > 0, text.utf8.count <= 128_000 else { return nil }
                var tokens = [llama_token](repeating: 0, count: limit)
                let n = llama_tokenize(vocab, text, Int32(text.utf8.count), &tokens, Int32(limit), false, true)
                guard n > 0, n <= limit else { return nil }
                return Array(tokens.prefix(Int(n)))
            }

            let budget = capacity - answerLimit
            guard let current = generation.messages.last, current.role == .user else {
                throw BotError("Enter a message first.")
            }
            guard let start = encode(section("system", generation.instructions), limit: budget),
                let end = encode(
                    section("user", current.text) + "<|im_start|>assistant\n", limit: budget - start.count)
            else {
                throw BotError(
                    "This is too long for Qwen. Shorten the current message, files or bot instructions.")
            }
            var remaining = budget - start.count - end.count
            var history: [[llama_token]] = []
            for message in generation.messages.dropLast().reversed() {
                try Task.checkCancellation()
                guard let tokens = encode(section(message.role.rawValue, message.text), limit: remaining) else {
                    break
                }
                remaining -= tokens.count
                history.append(tokens)
            }
            return start + history.reversed().flatMap { $0 } + end
        }

        // The on-device actor serializes requests. Use a fresh context and
        // sampler for each turn, and release weight mappings even on Stop.
        static func reply(_ generation: Generation, url: URL?, update: Snapshot) async throws -> String {
            guard let url, url.isFileURL else {
                throw BotError("The bundled Qwen model is missing. Reinstall Open Bot.")
            }
            try Task.checkCancellation()
            _ = initialized
            var config = llama_model_default_params()
            // Avoid Metal submissions when iOS backgrounds or locks the app.
            config.n_gpu_layers = 0
            let imported: Bool
            if case .imported = generation.localModel {
                imported = true
                config.check_tensors = true
            } else {
                imported = false
            }
            let label = imported ? "This model" : "Qwen"
            guard let model = llama_model_load_from_file(url.path, config) else {
                try Task.checkCancellation()
                throw BotError(
                    label + " couldn’t load. Try another file, the included model or closing other apps.")
            }
            defer { llama_model_free(model) }
            try Task.checkCancellation()
            guard let vocab = llama_model_get_vocab(model) else { throw BotError("Missing model vocabulary.") }
            let input: [llama_token]
            if imported {
                guard llama_model_n_ctx_train(model) >= capacity, llama_vocab_n_tokens(vocab) > 0,
                    llama_vocab_n_tokens(vocab) <= 300_000
                else { throw LocalModelInspection.invalid }
                input = try ImportedPrompt(model: model, vocab: vocab, budget: capacity - answerLimit).render(
                    generation)
            } else {
                input = try prompt(generation, vocab: vocab)
            }
            var params = llama_context_default_params()
            params.n_ctx = UInt32(capacity)
            params.n_batch = UInt32(batchSize)
            params.n_ubatch = UInt32(batchSize)
            params.n_threads = 2
            params.n_threads_batch = 3
            params.offload_kqv = false
            params.op_offload = false
            let error = BotError(label + " couldn’t finish this reply. Try a shorter message.")
            guard let context = llama_init_from_model(model, params) else { throw error }
            defer { llama_free(context) }
            guard let batch = llama_batch_ext_init(context) else { throw error }
            defer { llama_batch_ext_free(batch) }
            guard let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params()) else {
                throw error
            }
            defer { llama_sampler_free(sampler) }
            if let limit = generation.choiceLimit {
                guard (0...24).contains(limit) else { throw BotError("Too many options for this task.") }
                let choices = (0...limit).map { "\"\($0)\"" }.joined(separator: " | ")
                let grammar = "root ::= " + choices + "\n"
                guard let restricted = llama_sampler_init_grammar(vocab, grammar, "root") else {
                    throw BotError("Couldn’t limit this decision to the available options.")
                }
                llama_sampler_chain_add(sampler, restricted)
            } else {
                llama_sampler_chain_add(
                    sampler, llama_sampler_init_penalties(llama_vocab_n_tokens(vocab), 64, 1.08, 0, 0))
            }
            llama_sampler_chain_add(sampler, llama_sampler_init_greedy())

            var position: Int32 = 0
            func evaluate(_ tokens: ArraySlice<llama_token>) throws {
                try Task.checkCancellation()
                llama_batch_ext_clear(batch)
                for token in tokens {
                    let index = llama_batch_ext_add_token(batch, 0, token)
                    guard index >= 0, llama_batch_ext_set_pos(batch, index, &position),
                        llama_batch_ext_set_output_logits(batch, index, index == tokens.count - 1)
                    else { throw error }
                    position += 1
                }
                guard llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0 else { throw error }
            }
            for offset in stride(from: 0, to: input.count, by: batchSize) {
                try evaluate(input[offset..<min(offset + batchSize, input.count)])
            }

            var bytes: [UInt8] = []
            var piece = [CChar](repeating: 0, count: 512)
            var lastUpdate: ContinuousClock.Instant?
            var done = false
            for _ in 0..<(generation.choiceLimit == nil ? answerLimit : 8) {
                try Task.checkCancellation()
                let token = llama_sampler_sample(sampler, context, -1)
                if llama_vocab_is_eog(vocab, token) {
                    done = true
                    break
                }
                let size = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, false)
                guard size >= 0, size <= piece.count else { throw error }
                bytes.append(contentsOf: piece.prefix(Int(size)).map { UInt8(bitPattern: $0) })
                // A token can contain part of a UTF-8 scalar. Only stream
                // complete text and avoid writing the transcript per byte.
                let now = ContinuousClock.now
                if lastUpdate.map({ $0.duration(to: now) > .milliseconds(65) }) ?? true,
                    let text = String(validating: bytes, as: UTF8.self), !text.isEmpty
                {
                    await update(text)
                    lastUpdate = now
                }
                try evaluate([token][...])
            }
            try Task.checkCancellation()
            var result = String(decoding: bytes, as: UTF8.self).trimmed
            guard !result.isEmpty else { throw error }
            if !done { result += "…" }
            await update(result)
            return result
        }
    }
#endif
