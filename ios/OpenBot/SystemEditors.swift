import EventKit
import EventKitUI
import MessageUI
import SwiftUI

struct SystemEvent: Identifiable {
    let id = UUID()
    var existing: EKEvent?
    var start: Date?
    var end: Date?
    var title = ""
    var allDay = false

    static func new(_ value: String = "") -> Self {
        let item = ScheduledTitle.parse(value)
        return Self(start: item.date, title: item.title, allDay: item.date != nil && !item.hasTime)
    }
}

// All event changes go through Apple's editor or the separately confirmed
// single-item delete action. The app never derives attendees from a prompt.
struct EventEditor: UIViewControllerRepresentable {
    let store: EKEventStore
    let selection: SystemEvent
    let receipt: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Delegate {
        Delegate(dismiss, existing: selection.existing != nil, receipt: receipt)
    }
    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let editor = EKEventEditViewController()
        editor.eventStore = store
        editor.editViewDelegate = context.coordinator
        if let event = selection.existing {
            editor.event = event
        } else {
            let next = EKEvent(eventStore: store)
            if !selection.title.isEmpty { next.title = selection.title }
            if let start = selection.start {
                next.isAllDay = selection.allDay
                next.startDate = start
                next.endDate =
                    selection.end
                    ?? Calendar.current.date(
                        byAdding: selection.allDay ? .day : .hour, value: 1, to: start)
            }
            editor.event = next
        }
        return editor
    }
    func updateUIViewController(_ editor: EKEventEditViewController, context: Context) {}
    @MainActor final class Delegate: NSObject, EKEventEditViewDelegate {
        let dismiss: DismissAction
        let existing: Bool
        let receipt: (String) -> Void
        init(_ dismiss: DismissAction, existing: Bool, receipt: @escaping (String) -> Void) {
            self.dismiss = dismiss
            self.existing = existing
            self.receipt = receipt
        }
        nonisolated func eventEditViewController(
            _ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction
        ) {
            let saved = action == .saved
            let deleted = action == .deleted
            Task { @MainActor in
                if saved { receipt(existing ? "Updated the event." : "Added the event to Calendar.") }
                if deleted { receipt("Deleted the event.") }
                dismiss()
            }
        }
    }
}

struct MailEditor: UIViewControllerRepresentable {
    let bodyText: String
    var subject = ""
    var recipient = ""
    var files: [MailFile] = []
    var finished: (@MainActor (MFMailComposeResult) -> Void)?
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Delegate { Delegate(dismiss, finished: finished) }
    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let editor = MFMailComposeViewController()
        editor.mailComposeDelegate = context.coordinator
        editor.setSubject(subject)
        if !recipient.isEmpty { editor.setToRecipients([recipient]) }
        editor.setMessageBody(bodyText, isHTML: false)
        for file in files {
            editor.addAttachmentData(
                file.data, mimeType: file.reference.mediaType, fileName: file.reference.name)
        }
        return editor
    }
    func updateUIViewController(_ editor: MFMailComposeViewController, context: Context) {}
    @MainActor final class Delegate: NSObject, MFMailComposeViewControllerDelegate {
        let dismiss: DismissAction
        private var finished: (@MainActor (MFMailComposeResult) -> Void)?
        init(_ dismiss: DismissAction, finished: (@MainActor (MFMailComposeResult) -> Void)?) {
            self.dismiss = dismiss
            self.finished = finished
        }
        nonisolated func mailComposeController(
            _ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult,
            error: Error?
        ) {
            let code = (error == nil ? result : MFMailComposeResult.failed).rawValue
            Task { @MainActor [self] in
                let callback = finished
                finished = nil
                dismiss()
                callback?(MFMailComposeResult(rawValue: code) ?? .failed)
            }
        }
    }
}

struct MessageEditor: UIViewControllerRepresentable {
    let bodyText: String
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Delegate { Delegate(dismiss) }
    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let editor = MFMessageComposeViewController()
        editor.messageComposeDelegate = context.coordinator
        editor.body = bodyText
        return editor
    }
    func updateUIViewController(_ editor: MFMessageComposeViewController, context: Context) {}
    final class Delegate: NSObject, MFMessageComposeViewControllerDelegate {
        let dismiss: DismissAction
        init(_ dismiss: DismissAction) { self.dismiss = dismiss }
        func messageComposeViewController(
            _ controller: MFMessageComposeViewController,
            didFinishWith result: MessageComposeResult
        ) {
            Task { @MainActor [dismiss] in dismiss() }
        }
    }
}
