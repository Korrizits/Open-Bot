import Foundation

/// Drafting happens on the phone. No page contents, input labels, browser
/// session, user history, files or service credentials enter the prompt.
struct WebsiteDraft: Equatable, Sendable {
    enum Purpose: String, CaseIterable, Sendable {
        case comment, description, feedback, message, note, question, subject, summary, title
    }

    let purpose: Purpose
    let limit: Int
    let multiline: Bool

    init(purpose: Purpose, limit: Int, multiline: Bool) throws {
        guard (1...2_000).contains(limit), multiline || limit <= 240 else {
            throw BotError("Choose another field.")
        }
        self.purpose = purpose
        self.limit = limit
        self.multiline = multiline
    }

    func check(_ text: String) throws -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf16.count <= limit,
            multiline || !value.contains(where: \.isNewline),
            !value.unicodeScalars.contains(where: {
                $0.properties.isBidiControl || ($0.properties.generalCategory == .control && $0.value != 10)
            })
        else { throw BotError("Use plain text that fits in this field.") }
        return value
    }

    func request(_ goal: String, model: LocalModel) throws -> Generation {
        let text = try goal.checked("instructions for your bot", limit: 1_200)
        let layout = multiline ? "Plain text only." : "Use a single line."
        return Generation(
            instructions: """
                Write a short \(purpose.rawValue) for a website field. \(layout) Maximum \(limit) characters.
                Return only the proposed wording. The owner will review it. Do not claim to have submitted anything.
                Do not add passwords, secrets or personal details not supplied by the owner.
                """, messages: [.init(role: .user, text: text)], localModel: model)
    }
}
