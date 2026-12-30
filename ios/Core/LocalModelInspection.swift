import Foundation

/// Read only a bounded header before handing a local model to the native runtime.
/// GGUF v3 is little-endian. Never allocate from a length found in the file.
/// This checks file structure and device limits. It cannot establish provenance.
struct LocalModelInspection: Equatable, Sendable {
    static let headerLimit = 32 * 1024 * 1024
    static let byteLimit: Int64 = 1_700_000_000
    static let parameterLimit: UInt64 = 2_100_000_000
    static let architectures: Set<String> = ["qwen2", "qwen3", "llama", "gemma2", "gemma3", "phi3"]
    let architecture: String
    let parameters: UInt64
    let vocabulary: Int
    let context: Int

    static func inspect(_ url: URL, size: Int64) throws -> Self {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        guard size > 0, size <= byteLimit, let data = try input.read(upToCount: headerLimit) else {
            throw BotError("Choose a GGUF model up to 1.7 GB.")
        }
        return try inspect(header: data, size: size)
    }

    static func inspect(header: Data, size: Int64) throws -> Self {
        guard size > 0, size <= byteLimit, header.count <= headerLimit, header.count <= size else {
            throw invalid
        }
        return try header.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            var input = Cursor(buffer: buffer)
            guard try input.word() == 0x4655_4747, try input.word() == 3 else {
                throw BotError("Choose a single little-endian GGUF version 3 file.")
            }
            let count = try input.length(maximum: 4096)
            let fieldCount = try input.length(maximum: 2048)
            guard count > 0, fieldCount > 0 else { throw invalid }
            var metadata = Metadata()
            var keys = Set<String>()
            for _ in 0..<fieldCount {
                let key = try input.key()
                guard keys.insert(key).inserted,
                    !key.hasPrefix("split."), !key.hasPrefix("adapter.")
                else { throw invalid }
                try metadata.record(key, from: &input)
            }
            let family = metadata.architecture
            guard architectures.contains(family), metadata.hasChatTemplate,
                ["gpt2", "llama", "gemma"].contains(metadata.tokenizer),
                let context = metadata.numbers[family + ".context_length"],
                (4096...4_194_304).contains(context),
                let depth = metadata.numbers[family + ".block_count"], (1...48).contains(depth),
                let width = metadata.numbers[family + ".embedding_length"], (64...4096).contains(width),
                let feed = metadata.numbers[family + ".feed_forward_length"], (64...32_768).contains(feed),
                let heads = metadata.numbers[family + ".attention.head_count"], (1...64).contains(heads),
                let vocabulary = metadata.tokenCount, (256...300_000).contains(vocabulary)
            else {
                throw BotError(
                    "Use a supported, compact instruct model with a chat template and at least 4,096 tokens of context."
                )
            }
            guard metadata.parallelArrays.allSatisfy({ $0 == vocabulary }),
                metadata.numbers["tokenizer.ggml.eos_token_id"] != nil,
                metadata.tokenizer != "gpt2" || metadata.hasMerges
            else { throw invalid }
            let kv = metadata.numbers[family + ".attention.head_count_kv"] ?? heads
            let keySize = metadata.numbers[family + ".attention.key_length"] ?? (width / heads)
            let valueSize = metadata.numbers[family + ".attention.value_length"] ?? keySize
            guard kv > 0, kv <= heads, heads % kv == 0,
                (8...512).contains(keySize), (8...512).contains(valueSize),
                depth * kv * (keySize + valueSize) * 4096 * 2 <= 512 * 1024 * 1024
            else {
                throw BotError("This model needs a larger working memory than this app allows.")
            }
            for (key, value) in metadata.numbers
            where key.hasPrefix("tokenizer.ggml.") && key.hasSuffix("_token_id") {
                guard value < vocabulary else { throw invalid }
            }
            let alignment = metadata.numbers["general.alignment"] ?? 32
            guard [16, 32, 64, 128, 256, 512, 1024, 2048, 4096].contains(alignment) else { throw invalid }
            let total = try input.tensorDirectory(
                count: count, alignment: alignment, size: size,
                width: width, depth: depth, vocabulary: vocabulary)
            return Self(architecture: family, parameters: total, vocabulary: vocabulary, context: context)
        }
    }

    static let invalid = BotError("The model file is incomplete, split, or has unsupported GGUF data.")

    private struct Metadata {
        var numbers = [String: Int]()
        var architecture = ""
        var hasChatTemplate = false
        var tokenCount: Int?
        var parallelArrays = [Int]()
        var tokenizer = ""
        var hasMerges = false

        mutating func record(_ key: String, from input: inout Cursor) throws {
            let type = try input.word()
            if key == "general.alignment" || key.hasSuffix("_token_id") || key.hasSuffix(".head_count_kv")
                || key.hasSuffix(".key_length") || key.hasSuffix(".value_length")
            {
                guard type == 4 else { throw invalid }
            }
            if key == "general.type" { guard type == 8 else { throw invalid } }
            switch type {
            case 4: numbers[key] = Int(try input.word())
            case 8:
                let length = try input.length(maximum: 1_048_576)
                if key == "general.architecture" {
                    guard (1...32).contains(length) else { throw invalid }
                    architecture = try input.text(length)
                } else if key == "tokenizer.ggml.model" {
                    guard length <= 32 else { throw invalid }
                    tokenizer = try input.text(length)
                } else if key == "general.type" {
                    guard length == 5, try input.text(length) == "model" else { throw invalid }
                } else if key == "tokenizer.chat_template" {
                    guard (1...131_072).contains(length) else { throw invalid }
                    let template = try input.text(length)
                    hasChatTemplate = template.contains("messages")
                } else {
                    try input.advance(length)
                }
            case 9:
                let item = try input.word()
                let count = try input.length(maximum: 524_288)
                if key == "tokenizer.ggml.tokens" {
                    guard item == 8 else { throw invalid }
                    tokenCount = count
                } else if key == "tokenizer.ggml.merges" {
                    guard item == 8, count > 0 else { throw invalid }
                    hasMerges = true
                } else if key == "tokenizer.ggml.token_type" || key == "tokenizer.ggml.scores" {
                    guard item == (key == "tokenizer.ggml.scores" ? 6 : 5) else { throw invalid }
                    parallelArrays.append(count)
                }
                if item == 8 {
                    for n in 0..<count {
                        if n % 4096 == 0 { try Task.checkCancellation() }
                        let bytes = try input.length(maximum: 65_536)
                        try input.advance(bytes)
                    }
                } else {
                    try input.advance(count * Cursor.stride(of: item))
                }
            default: try input.advance(Cursor.stride(of: type))
            }
        }
    }

    private struct Cursor {
        let buffer: UnsafeRawBufferPointer
        var offset = 0

        static func stride(of type: UInt32) throws -> Int {
            switch type {
            case 0, 1, 7: return 1
            case 2, 3: return 2
            case 4, 5, 6: return 4
            case 10...12: return 8
            default: throw invalid
            }
        }
        mutating func advance(_ count: Int) throws {
            guard count >= 0, count <= buffer.count - offset else { throw invalid }
            offset += count
        }
        mutating func word() throws -> UInt32 {
            try advance(4)
            return UInt32(littleEndian: buffer.loadUnaligned(fromByteOffset: offset - 4, as: UInt32.self))
        }
        mutating func length(maximum: Int) throws -> Int {
            try advance(8)
            let n = UInt64(littleEndian: buffer.loadUnaligned(fromByteOffset: offset - 8, as: UInt64.self))
            guard n <= UInt64(maximum) else { throw invalid }
            return Int(n)
        }
        mutating func text(_ size: Int) throws -> String {
            let start = offset
            try advance(size)
            guard let value = String(bytes: buffer[start..<offset], encoding: .utf8), !value.utf8.contains(0)
            else { throw invalid }
            return value
        }
        mutating func key() throws -> String {
            let n = try length(maximum: 256)
            let value = try text(n)
            guard !value.isEmpty, value.utf8.allSatisfy({ (33...126).contains($0) }) else { throw invalid }
            return value
        }

        mutating func tensorDirectory(
            count: Int, alignment: Int, size: Int64, width: Int, depth: Int, vocabulary: Int
        ) throws -> UInt64 {
            var names = Set<String>()
            var intervals = [Range<Int>]()
            var parameters: UInt64 = 0
            for _ in 0..<count {
                let name = try key()
                guard name.utf8.count < 64, names.insert(name).inserted else { throw invalid }
                let n = try word()
                guard (1...4).contains(n) else { throw invalid }
                var quantity: UInt64 = 1
                var dimensions = [Int]()
                for _ in 0..<n {
                    let dim = try length(maximum: 524_288)
                    guard dim > 0, quantity <= parameterLimit / UInt64(dim) else { throw invalid }
                    dimensions.append(dim)
                    quantity *= UInt64(dim)
                }
                if name == "token_embd.weight" || name == "output.weight" {
                    guard dimensions == [width, vocabulary] else { throw invalid }
                }
                if name == "output_norm.weight" {
                    guard dimensions == [width] else { throw invalid }
                }
                parameters += quantity
                guard parameters <= parameterLimit else {
                    throw BotError("Choose a compact model up to 2.1B parameters.")
                }
                let (block, bytes) = try Self.layout(try word())
                let position = try length(maximum: Int(size))
                guard dimensions[0] % block == 0, position % alignment == 0 else { throw invalid }
                let end = position + Int(quantity) / block * bytes
                guard end <= size else { throw invalid }
                intervals.append(position..<end)
            }
            guard names.contains("token_embd.weight"), names.contains("output_norm.weight") else {
                throw invalid
            }
            for layer in 0..<depth {
                let prefix = "blk.\(layer)."
                guard names.contains(prefix + "attn_norm.weight"),
                    names.contains(prefix + "attn_output.weight"),
                    names.contains(prefix + "ffn_down.weight"),
                    names.contains(prefix + "attn_q.weight") || names.contains(prefix + "attn_qkv.weight")
                else { throw invalid }
            }
            let start = ((offset + alignment - 1) / alignment) * alignment
            var next = 0
            for range in intervals.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                guard range.lowerBound >= next, range.upperBound <= Int(size) - start else { throw invalid }
                next = range.upperBound
            }
            return parameters
        }

        // ggml blocks used by compact F32/F16/BF16 and Q2_K through Q8_0 files.
        static func layout(_ kind: UInt32) throws -> (Int, Int) {
            switch kind {
            case 0: return (1, 4)
            case 1, 30: return (1, 2)
            case 2: return (32, 18)
            case 3: return (32, 20)
            case 6: return (32, 22)
            case 7: return (32, 24)
            case 8: return (32, 34)
            case 10: return (256, 84)
            case 11: return (256, 110)
            case 12: return (256, 144)
            case 13: return (256, 176)
            case 14: return (256, 210)
            default: throw BotError("This quantization is unsupported. Choose a Q4_K_M or Q5_K_M model.")
            }
        }
    }
}
