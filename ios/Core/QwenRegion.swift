import Foundation

/// A dedicated Model Studio endpoint consists of one workspace label and
/// one of these six regional labels. Never accept an arbitrary domain here.
enum QwenRegion: String, CaseIterable, Sendable {
    case singapore = "ap-southeast-1"
    case beijing = "cn-beijing"
    case virginia = "us-east-1"
    case frankfurt = "eu-central-1"
    case tokyo = "ap-northeast-1"
    case hongKong = "cn-hongkong"

    var name: String {
        switch self {
        case .singapore: "Singapore"
        case .beijing: "Beijing"
        case .virginia: "Virginia"
        case .frankfurt: "Frankfurt"
        case .tokyo: "Tokyo"
        case .hongKong: "Hong Kong"
        }
    }

    func location(workspace: String) -> String {
        workspace.trimmed.lowercased() + "." + rawValue
    }

    static func endpoint(_ location: String) -> String? {
        let parts = location.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let region = Self(rawValue: String(parts[1])),
            (2...63).contains(parts[0].utf8.count),
            parts[0].first != "-", parts[0].last != "-",
            parts[0].utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 })
        else { return nil }
        return "https://\(parts[0]).\(region.rawValue).maas.aliyuncs.com/compatible-mode/v1"
    }
}
