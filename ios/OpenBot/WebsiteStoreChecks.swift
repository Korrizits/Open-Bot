#if DEBUG && targetEnvironment(simulator)
    import Foundation
    import WebKit

    @MainActor enum WebsiteStoreChecks {
        static func seed(_ app: Workshop) async throws {
            guard CommandLine.arguments.contains("--ui-test"), let id = app.state.primaryID,
                app.disk.directory.path.contains("/ui-")
            else { throw BotError("Use a disposable chat.") }
            let store = WKWebsiteDataStore(forIdentifier: id)
            for host in ["example.org", "example.net"] {
                guard
                    let cookie = HTTPCookie(properties: [
                        .domain: host, .path: "/", .name: "openbot-ui-check", .value: "disposable",
                        .secure: "TRUE", .expires: Date().addingTimeInterval(1800),
                    ])
                else { throw BotError("Cannot create an isolated test record.") }
                await store.httpCookieStore.setCookie(cookie)
            }
            let duplicate = WKWebsiteDataStore(forIdentifier: id)
            let saved = await StoredWebsite.list(in: duplicate)
            let secondID = UUID()
            let second = await StoredWebsite.list(in: WKWebsiteDataStore(forIdentifier: secondID))
            let ephemeral = await StoredWebsite.list(in: WKWebsiteDataStore.nonPersistent())
            try? await WKWebsiteDataStore.remove(forIdentifier: secondID)
            guard Set(saved.map(\.id)) == Set(["example.org", "example.net"]), second.isEmpty, ephemeral.isEmpty
            else { throw BotError("The test browser stores did not stay separate.") }
            try app.change { state in
                state.edit(id) {
                    $0.saveWebsiteData = true
                    $0.draft = Draft(text: "/web")
                }
            }
        }
    }
#endif
