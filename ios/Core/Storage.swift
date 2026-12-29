import Foundation
import Security

// Credentials never cross the Codable model boundary. Use a fresh account
// for a replacement connection so an old key cannot follow a changed host.
struct KeySlot: Codable, Equatable, Hashable, Sendable {
    let model: UUID
    let version: UUID?
    var account: String { model.uuidString + (version.map { "." + $0.uuidString } ?? "") }
}

protocol ModelKeys: Sendable {
    func save(_ key: String, id: KeySlot) throws
    func read(_ id: KeySlot) throws -> String
    func remove(_ id: KeySlot) throws
}

struct SecretStore: ModelKeys {
    private var service: String { (Bundle.main.bundleIdentifier ?? "app.openbot") + ".model-key" }

    private func query(_ id: KeySlot) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.account,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    func save(_ key: String, id: KeySlot) throws {
        guard !key.isEmpty else { return }
        var item = query(id)
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
            throw BotError("Couldn’t save the key to Keychain. Unlock your phone and try again.")
        }
    }

    func read(_ id: KeySlot) throws -> String {
        var item = query(id)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var object: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &object) == errSecSuccess,
            let data = object as? Data, let value = String(data: data, encoding: .utf8)
        else {
            throw BotError("The API key is unavailable. Unlock your phone or reconnect this model.")
        }
        return value
    }

    func remove(_ id: KeySlot) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BotError("Unlock your phone to remove this key from Keychain.")
        }
    }
}

struct WorkspaceDisk: Sendable {
    let directory: URL
    private var index: URL { directory.appendingPathComponent("workspace.json") }

    static var local: WorkspaceDisk {
        WorkspaceDisk(
            directory: URL.applicationSupportDirectory.appendingPathComponent("OpenBot", isDirectory: true))
    }

    private func prepare() throws {
        var url = directory
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        #if os(iOS)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        #endif
    }

    func load() throws -> Workspace {
        // Failure to read a protected or damaged file must never reset it.
        do {
            let data = try Data(contentsOf: index)
            var workspace = try JSONDecoder().decode(Workspace.self, from: data)
            try workspace.recover()
            return workspace
        } catch CocoaError.fileReadNoSuchFile {
            return Workspace()
        }
    }

    private func write(_ data: Data, to url: URL) throws {
        try prepare()
        #if os(iOS)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
            try data.write(to: url, options: [.atomic])
        #endif
    }

    func save(_ workspace: Workspace) throws {
        try write(JSONEncoder().encode(workspace), to: index)
    }

    func store(_ bytes: Data, as document: Document) throws {
        guard bytes.count == document.byteCount, bytes.count <= 12 * 1024 * 1024 else {
            throw BotError("Choose a file under 12 MB.")
        }
        try write(bytes, to: url(for: document))
    }

    func url(for document: Document) -> URL {
        // No part of the imported filename is used as a local path.
        directory.appendingPathComponent(document.storageName)
    }

    func discard(_ file: Document) throws {
        do { try FileManager.default.removeItem(at: url(for: file)) } catch CocoaError.fileNoSuchFile {}
    }
}
