import Foundation

struct BotError: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var key: String {
        trimmed.folding(
            options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
    func checked(_ label: String, limit: Int, required: Bool = true) throws -> String {
        let value = trimmed
        if required && value.isEmpty { throw BotError("Enter \(label).") }
        guard value.count <= limit, !value.contains("\0") else {
            throw BotError("Use up to \(limit) characters for \(label).")
        }
        return value
    }
}
