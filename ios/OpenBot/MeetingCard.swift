import EventKit
import SwiftUI

extension AgendaStore {
    // Keep all event details inside EventKit. Only free start times ever
    // leave this function, never event names, accounts or attendee lists.
    private static func occupied(_ range: DateInterval, store: EKEventStore) throws -> [DateInterval] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            throw BotError("Allow Calendar access in Settings to check your availability.")
        }
        let predicate = store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil)
        return store.events(matching: predicate).compactMap { event in
            guard event.status != .canceled, event.availability != .free, let start = event.startDate,
                let end = event.endDate, start < end
            else { return nil }
            return DateInterval(start: start, end: end)
        }
    }

    static func openings(_ request: MeetingRequest, store: EKEventStore) async throws -> MeetingOptions {
        try await allow(.calendar, store: store)
        let now = Date()
        let span = try request.range.span(around: now)
        return try request.propose(around: now, busy: occupied(span, store: store))
    }

    static func prepareEvent(_ request: MeetingOptions, at date: Date, store: EKEventStore) throws
        -> SystemEvent
    {
        let range = try request.appointment(date, now: Date(), busy: [])
        let verified = try request.appointment(date, now: Date(), busy: occupied(range, store: store))
        return SystemEvent(start: verified.start, end: verified.end, title: request.request.title)
    }
}

struct MeetingCard: View {
    private struct Edit: Identifiable {
        let store: EKEventStore
        let event: SystemEvent
        var id: UUID { event.id }
    }

    let room: UUID
    let post: UUID
    let options: MeetingOptions
    @Environment(Workshop.self) private var app
    @State private var edit: Edit?
    @State private var problem: String?
    @State private var refreshing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: options.saved ? "calendar.badge.checkmark" : "calendar")
                    .foregroundStyle(.blue).font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Calendar").font(.subheadline.weight(.semibold))
                    Text("This iPhone · \(options.request.length) min").font(.caption).foregroundStyle(
                        .secondary)
                }
                Spacer()
                if !options.saved {
                    Button {
                        Task { await refresh() }
                    } label: {
                        if refreshing {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise").frame(width: 36, height: 36)
                        }
                    }.accessibilityLabel("Refresh openings").disabled(refreshing)
                }
            }
            Divider()
            Text(options.summary).font(.subheadline)
            if !options.saved {
                ForEach(Array(options.starts.prefix(3).enumerated()), id: \.offset) { index, date in
                    Button {
                        choose(date)
                    } label: {
                        HStack(spacing: 12) {
                            Text(["A", "B", "C"][index]).font(.caption.weight(.semibold))
                                .frame(width: 26, height: 26).background(.quaternary, in: .circle)
                            Text(
                                date.formatted(
                                    .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                            )
                            .font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 42).contentShape(.rect)
                    }.disabled(refreshing).accessibilityIdentifier("meeting.option.\(index)")
                }
                Text("Your calendar only. Add guests in the event editor.").font(.caption).foregroundStyle(
                    .secondary)
            }
        }
        .buttonStyle(.plain)
        .padding(14).frame(maxWidth: 304, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(.quaternary, lineWidth: 1) }
        .sheet(item: $edit) { session in
            EventEditor(store: session.store, selection: session.event) { _ in
                let receipt = MeetingOptions(request: options.request, starts: [], saved: true)
                do { try app.updateOpenings(receipt, replacing: options, in: room, post: post) } catch {
                    problem = "The calendar changed, but this receipt couldn’t be saved."
                }
            }
        }
        .problem($problem)
    }

    private func choose(_ date: Date) {
        do {
            let store = EKEventStore()
            let event = try AgendaStore.prepareEvent(options, at: date, store: store)
            guard app.room(room)?.post(post)?.meeting == options else {
                throw BotError("The times changed. Review the latest options.")
            }
            edit = Edit(store: store, event: event)
        } catch { problem = error.localizedDescription }
    }

    private func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let original = options
        do {
            let fresh = try await AgendaStore.openings(original.request, store: EKEventStore())
            try app.updateOpenings(fresh, replacing: original, in: room, post: post)
        } catch { problem = error.localizedDescription }
    }
}
