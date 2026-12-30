import Foundation
import Testing

@testable import OpenBotCore

private func releaseData(_ version: String = "0.10.0", replacing: String = "unused", with value: String = "")
    -> Data
{
    let repo = "https://github.com/Korrizits/Open-Bot/releases"
    let file = "Open-Bot-\(version)-iPhone-unsigned.ipa"
    let json = """
        {"tag_name":"v\(version)","draft":false,"prerelease":false,
         "html_url":"\(repo)/tag/v\(version)",
         "assets":[{"name":"\(file)","state":"uploaded","size":400,
         "browser_download_url":"\(repo)/download/v\(version)/\(file)"}]}
        """
    return Data(json.replacingOccurrences(of: replacing, with: value).utf8)
}

@Test func phoneUpdateRequiresANewerStableVersion() throws {
    let next = try PhoneRelease.latest(releaseData(), installed: "0.9.12")
    #expect(next?.version == "0.10.0")
    #expect(next?.page.absoluteString == "https://github.com/Korrizits/Open-Bot/releases/tag/v0.10.0")
    #expect(try PhoneRelease.latest(releaseData(), installed: "0.10.0") == nil)
    #expect(try PhoneRelease.latest(releaseData(), installed: "1.0.0") == nil)
    for invalid in ["0.01.0", "1.0.0-beta", "1.0", "1.2.3/other", "1.+1.3"] {
        #expect(throws: (any Error).self) {
            _ = try PhoneRelease.latest(releaseData(invalid), installed: "0.9.0")
        }
    }
}

@Test func phoneUpdateRejectsIncompleteOrUntrustedMetadata() {
    for (source, replacement) in [
        ("github.com", "github.com.example.org"), ("/download/", "/other/"),
        ("iPhone-unsigned.ipa", "Mac.dmg"), ("uploaded", "starter"),
        ("\"size\":400", "\"size\":0"), ("\"draft\":false", "\"draft\":true"),
        ("\"prerelease\":false", "\"prerelease\":true"),
    ] {
        #expect(throws: (any Error).self) {
            _ = try PhoneRelease.latest(releaseData(replacing: source, with: replacement), installed: "0.9.0")
        }
    }
}

@Test func phoneUpdateChecksRequireOptInAndRespectTheDailyInterval() {
    let now = Date(timeIntervalSince1970: 500_000)
    #expect(!PhoneRelease.due(enabled: false, last: nil, now: now))
    #expect(PhoneRelease.due(enabled: true, last: nil, now: now))
    #expect(!PhoneRelease.due(enabled: true, last: now.addingTimeInterval(-86_399), now: now))
    #expect(PhoneRelease.due(enabled: true, last: now.addingTimeInterval(-86_400), now: now))
    #expect(PhoneRelease.due(enabled: true, last: now.addingTimeInterval(100), now: now))
}
