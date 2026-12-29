import Foundation
import WebKit

struct WebDraftField: Identifiable, Hashable {
    let document: WebDocument
    let id: String
    let label: String
    let draft: WebsiteDraft

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.document == rhs.document && lhs.label == rhs.label && lhs.draft == rhs.draft
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension ResearchBrowser {
    private static let fieldChanged = BotError(
        "This field changed or already has text. Check the page and try again.")

    func draftFields(in document: WebDocument) async throws -> [WebDraftField] {
        guard currentDocument == document, !controlled, PageAnchor.safeLink(document.url) else { return [] }
        let nonce = UUID().uuidString
        let record = try await fieldCommand(document, nonce: nonce, key: "", text: "")
        return (record["fields"] as? [[String: Any]] ?? []).prefix(8).compactMap { item in
            guard let index = item["index"] as? Int, (0..<8).contains(index),
                let label = item["label"] as? String, PageInstruction.visibleLabel(label) == label,
                let raw = item["purpose"] as? String, let purpose = WebsiteDraft.Purpose(rawValue: raw),
                let limit = item["limit"] as? Int, let multiline = item["multiline"] as? Bool,
                let draft = try? WebsiteDraft(purpose: purpose, limit: limit, multiline: multiline)
            else { return nil }
            return WebDraftField(document: document, id: "\(nonce).\(index)", label: label, draft: draft)
        }
    }

    /// This path is reachable only after the local review. It has no API for
    /// clicking a control, submitting a form, reading other values or retries.
    func fill(_ field: WebDraftField, approvedText: String) async throws {
        try Task.checkCancellation()
        guard currentDocument == field.document, !controlled, PageAnchor.safeLink(field.document.url),
            let nonce = field.id.split(separator: ".").first.map(String.init),
            UUID(uuidString: nonce) != nil
        else { throw Self.fieldChanged }
        let text = try field.draft.check(approvedText)
        manualInteraction = true
        setControl(true)
        defer {
            setControl(false)
            manualInteraction = true
        }
        let result = try await fieldCommand(field.document, nonce: nonce, key: field.id, text: text)
        guard result["filled"] as? Bool == true else { throw Self.fieldChanged }
    }

    private func fieldCommand(_ document: WebDocument, nonce: String, key: String, text: String) async throws
        -> [String: Any]
    {
        try Task.checkCancellation()
        guard currentDocument == document, controlled == !key.isEmpty else { throw Self.fieldChanged }
        let output = try await page.callAsyncJavaScript(
            WebDraftScript.source,
            arguments: ["expected": document.url.absoluteString, "nonce": nonce, "key": key, "text": text],
            in: nil, contentWorld: .defaultClient)
        try Task.checkCancellation()
        guard currentDocument == document, controlled == !key.isEmpty,
            let record = output as? [String: Any], record["protected"] as? Bool != true,
            record["error"] == nil
        else { throw Self.fieldChanged }
        return record
    }
}
