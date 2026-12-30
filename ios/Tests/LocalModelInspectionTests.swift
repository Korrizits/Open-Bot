import Foundation
import Testing

@testable import OpenBotCore

// A tiny header with synthetic, empty tensors. Never pass this to a native
// model loader. The live script separately exercises actual model weights.
struct GGUFExample {
    var version: UInt32 = 3
    var architecture = "qwen2"
    var template = "{{ messages }}"
    var vocabulary = 256
    var tokenizerTypes = 256
    var layers: UInt32 = 1
    var context: UInt32 = 4096
    var embed: UInt32 = 64
    var heads: UInt32 = 4
    var keyHeads: UInt32 = 2
    var tokenID: UInt32 = 1
    var alignment: UInt32 = 32
    var duplicateKey = false
    var extraKey = "test.value"
    var overlap = false
    var duplicateTensor = false
    var hugeTensor = false
    var tensorFormat: UInt32 = 0
    var misalign = false
    var invalidTokenLength = false
    var missingLayer = false
    var mismatchedEmbedding = false

    func bytes() -> Data {
        var data = Data("GGUF".utf8)
        func number<T: FixedWidthInteger>(_ raw: T) {
            withUnsafeBytes(of: raw.littleEndian) { data.append(contentsOf: $0) }
        }
        func count(_ value: Int) { number(UInt64(value)) }
        func text(_ value: String) {
            count(value.utf8.count)
            data.append(contentsOf: value.utf8)
        }
        func value(_ key: String, _ value: String) {
            text(key)
            number(UInt32(8))
            text(value)
        }
        func field(_ key: String, _ value: UInt32) {
            text(key)
            number(UInt32(4))
            number(value)
        }
        func array(_ key: String, _ type: UInt32, _ length: Int) {
            text(key)
            number(UInt32(9))
            number(type)
            count(length)
        }
        number(version)
        count(6)
        count(16)
        value("general.architecture", architecture)
        value("general.type", "model")
        field("general.alignment", alignment)
        field(architecture + ".context_length", context)
        field(architecture + ".block_count", layers)
        field(architecture + ".embedding_length", embed)
        field(architecture + ".feed_forward_length", 256)
        field(architecture + ".attention.head_count", heads)
        field(architecture + ".attention.head_count_kv", keyHeads)
        field("tokenizer.ggml.eos_token_id", tokenID)
        value("tokenizer.ggml.model", "gpt2")
        value("tokenizer.chat_template", template)
        array("tokenizer.ggml.tokens", 8, vocabulary)
        if invalidTokenLength { number(UInt64.max) }
        for id in 0..<vocabulary { text("w\(id)") }
        array("tokenizer.ggml.merges", 8, 1)
        text("w1 w2")
        array("tokenizer.ggml.token_type", 5, tokenizerTypes)
        for _ in 0..<tokenizerTypes { number(Int32(1)) }
        field(duplicateKey ? "general.alignment" : extraKey, 32)

        var end = 0
        func tensor(_ name: String, _ shape: [Int], kind: UInt32 = 0) {
            text(name)
            number(UInt32(shape.count))
            for dim in shape { count(dim) }
            number(kind)
            count(overlap ? 0 : end + (misalign ? 1 : 0))
            if !hugeTensor { end += shape.reduce(4, *) }
        }
        tensor("token_embd.weight", [64, mismatchedEmbedding ? 257 : 256])
        tensor("output_norm.weight", [64])
        tensor("blk.0.attn_norm.weight", [64])
        tensor("blk.0.attn_output.weight", hugeTensor ? [524288, 524288, 524288, 524288] : [64, 64])
        tensor(duplicateTensor ? "output_norm.weight" : "blk.0.ffn_down.weight", [256, 64])
        tensor(missingLayer ? "other" : "blk.0.attn_q.weight", [64, 64], kind: tensorFormat)
        while !data.count.isMultiple(of: 32) { data.append(0) }
        data.append(Data(repeating: 0, count: end))
        return data
    }

    func inspect() throws -> LocalModelInspection {
        let data = bytes()
        return try LocalModelInspection.inspect(header: data, size: Int64(data.count))
    }
}

@Test func headerReaderRequiresConsistentShapesAndSupportedChatModels() throws {
    let example = GGUFExample()
    let result = try example.inspect()
    #expect(result.architecture == "qwen2")
    #expect(result.context == 4096)
    #expect(result.vocabulary == 256)
    #expect(result.parameters == 41_088)
    for architecture in LocalModelInspection.architectures {
        #expect(try GGUFExample(architecture: architecture).inspect().architecture == architecture)
    }
    let bad: [GGUFExample] = [
        .init(version: 2), .init(architecture: "unsupported"), .init(template: ""),
        .init(template: "No conversation"),
        .init(tokenizerTypes: 255), .init(layers: 49), .init(context: 2048), .init(heads: 0),
        .init(keyHeads: 0),
        .init(heads: 3, keyHeads: 2), .init(tokenID: 256), .init(alignment: 0), .init(duplicateKey: true),
        .init(extraKey: "split.no"), .init(extraKey: "adapter.type"), .init(overlap: true),
        .init(duplicateTensor: true),
        .init(hugeTensor: true), .init(tensorFormat: 99), .init(misalign: true),
        .init(invalidTokenLength: true),
        .init(missingLayer: true), .init(mismatchedEmbedding: true),
    ]
    for invalid in bad { #expect(throws: BotError.self) { try invalid.inspect() } }
}

@Test func truncatedAndOversizedHeadersAreRejectedBeforeLoading() {
    let data = GGUFExample().bytes()
    let bytes = Int64(data.count)
    for length in [0, 3, 4, 7, 8, 12, 16, 20, 24, 32, 128, 276, 512, 2400, 4019] {
        #expect(throws: BotError.self) {
            try LocalModelInspection.inspect(header: Data(data.prefix(length)), size: bytes)
        }
    }
    for length in [-1, 0, bytes - 1, LocalModelInspection.byteLimit + 1, Int64.max] {
        #expect(throws: BotError.self) {
            try LocalModelInspection.inspect(header: Data(data.prefix(8000)), size: length)
        }
    }
    for offset in [0, 8, 16, 24] {
        var corrupt = data
        corrupt.replaceSubrange(offset..<(offset + 8), with: repeatElement(UInt8(255), count: 8))
        #expect(throws: BotError.self) { try LocalModelInspection.inspect(header: corrupt, size: bytes) }
    }
}
