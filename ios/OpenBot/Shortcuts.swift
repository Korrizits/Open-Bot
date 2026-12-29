import AppIntents
import Foundation

struct BotReference: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Bot")
    static let defaultQuery = BotQuery()
    let id: UUID
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct BotQuery: EntityStringQuery {
    @MainActor func entries() throws -> [BotReference] {
        let workspace = try LaunchCenter.shared.app?.state ?? WorkspaceDisk.local.load()
        return workspace.bots.filter { !$0.hidden }.map { BotReference(id: $0.id, name: $0.name) }
    }
    func entities(for identifiers: [UUID]) async throws -> [BotReference] {
        try await entries().filter { identifiers.contains($0.id) }
    }
    func entities(matching string: String) async throws -> [BotReference] {
        try await entries().filter { $0.name.localizedStandardContains(string) }
    }
    func suggestedEntities() async throws -> [BotReference] { try await entries() }
}

struct ListBots: AppIntent {
    static let title: LocalizedStringResource = "List Bots"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    func perform() async throws -> some IntentResult & ReturnsValue<[BotReference]> {
        .result(value: try await BotQuery().suggestedEntities())
    }
}

struct SendToBot: AppIntent {
    static let title: LocalizedStringResource = "Send Message"
    static var supportedModes: IntentModes { .foreground }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Bot") var bot: BotReference?
    @Parameter(title: "Message") var text: String
    @MainActor func perform() async throws -> some IntentResult {
        LaunchCenter.shared.request = Launch(room: bot?.id, action: .send(text))
        return .result()
    }
}

struct StartBotDictation: AppIntent {
    static let title: LocalizedStringResource = "Start Dictation"
    static var supportedModes: IntentModes { .foreground }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Bot") var bot: BotReference?
    @MainActor func perform() async throws -> some IntentResult {
        LaunchCenter.shared.request = Launch(room: bot?.id, action: .dictate)
        return .result()
    }
}

struct StartBotVoiceChat: AppIntent {
    static let title: LocalizedStringResource = "Start Voice Chat"
    static var supportedModes: IntentModes { .foreground }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Bot") var bot: BotReference?
    @MainActor func perform() async throws -> some IntentResult {
        LaunchCenter.shared.request = Launch(room: bot?.id, action: .talk)
        return .result()
    }
}

struct OpenBotShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ListBots(), phrases: ["List my bots in \(.applicationName)"],
            shortTitle: "List Bots", systemImageName: "person.2")
        AppShortcut(
            intent: SendToBot(), phrases: ["Send a message in \(.applicationName)"],
            shortTitle: "Send Message", systemImageName: "bubble.left")
        AppShortcut(
            intent: StartBotDictation(), phrases: ["Start dictation in \(.applicationName)"],
            shortTitle: "Start Dictation", systemImageName: "mic")
        AppShortcut(
            intent: StartBotVoiceChat(), phrases: ["Start voice chat in \(.applicationName)"],
            shortTitle: "Start Voice Chat", systemImageName: "waveform")
    }
}
