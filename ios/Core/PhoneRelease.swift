import Foundation

/// Discovery only. A sideloaded app cannot replace its own signed bundle.
struct PhoneRelease: Equatable, Sendable {
    let version: String
    let page: URL
    private static let repository = "https://github.com/Korrizits/Open-Bot/releases"

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let state: String
            let size: Int
            let browserDownloadUrl: String
        }
        let tagName: String
        let htmlUrl: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    static func due(enabled: Bool, last: Date?, now: Date) -> Bool {
        guard enabled else { return false }
        guard let last else { return true }
        return last > now || now.timeIntervalSince(last) >= 86_400
    }

    private static func parts(_ version: String) throws -> [Int] {
        let pieces = version.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = pieces.compactMap { Int($0) }
        guard numbers.count == 3, numbers.allSatisfy({ $0 >= 0 }),
            numbers.map(String.init).joined(separator: ".") == version
        else { throw BotError("Unrecognized release version.") }
        return numbers
    }

    static func newer(_ version: String, installed: String) throws -> Self? {
        let candidate = try parts(version)
        guard try parts(installed).lexicographicallyPrecedes(candidate),
            let page = URL(string: repository + "/tag/v" + version)
        else { return nil }
        return Self(version: version, page: page)
    }

    static func latest(_ data: Data, installed: String) throws -> Self? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let release = try decoder.decode(Release.self, from: data)
        let tag = release.tagName
        let version = String(tag.dropFirst())
        let filename = "Open-Bot-\(version)-iPhone-unsigned.ipa"
        let packages = release.assets.filter { $0.name == filename }
        guard !release.draft, !release.prerelease, tag.hasPrefix("v"),
            release.htmlUrl == repository + "/tag/" + tag,
            packages.count == 1, let package = packages.first,
            package.state == "uploaded", package.size > 0,
            package.browserDownloadUrl == repository + "/download/" + tag + "/" + filename
        else { throw BotError("No complete iPhone release found.") }
        return try newer(version, installed: installed)
    }

    static func check(installed: String) async throws -> Self? {
        let session = DirectSession().session(timeout: 15)
        defer { session.invalidateAndCancel() }
        guard let endpoint = URL(string: "https://api.github.com/repos/Korrizits/Open-Bot/releases/latest")
        else { throw BotError("Invalid update address.") }
        var request = URLRequest(url: endpoint)
        request.setValue("Open-Bot-iPhone", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == endpoint else {
            throw BotError("GitHub couldn’t return the release.")
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 512 * 1024 else { throw BotError("Release details are too large.") }
            data.append(byte)
        }
        try Task.checkCancellation()
        return try latest(data, installed: installed)
    }
}
