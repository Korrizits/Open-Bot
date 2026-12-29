#if DEBUG && targetEnvironment(simulator)
    import Contacts
    import EventKit
    import Foundation

    // Opt-in simulator-only integration exercise. New local calendars are
    // removed at the end of this run. No default or synced list is modified.
    @MainActor enum PhoneStoreChecks {
        static func exercise(_ app: Workshop) async throws {
            guard CommandLine.arguments.contains("--ui-test"),
                CommandLine.arguments.contains("--test-phone-store")
            else { return }
            let store = EKEventStore()
            try await AgendaStore.allow(.calendar, store: store)
            try await AgendaStore.allow(.reminders, store: store)
            let token = UUID().uuidString
            let date = Calendar.current.date(bySettingHour: 12, minute: 30, second: 0, of: Date()) ?? Date()

            func localCalendar(_ type: EKEntityType) throws -> EKCalendar {
                let calendar = EKCalendar(for: type, eventStore: store)
                guard let source = store.sources.first(where: { $0.sourceType == .local }) else {
                    throw BotError("Simulator has no local EventKit source.")
                }
                calendar.source = source
                calendar.title = "Open Bot UI test " + token
                try store.saveCalendar(calendar, commit: true)
                return calendar
            }
            let events = try localCalendar(.event)
            defer { try? store.removeCalendar(events, commit: true) }
            let list = try localCalendar(.reminder)
            defer { try? store.removeCalendar(list, commit: true) }

            let event = EKEvent(eventStore: store)
            event.title = "Demo appointment"
            event.startDate = date
            event.endDate = date.addingTimeInterval(1800)
            event.calendar = events
            try store.save(event, span: .thisEvent, commit: true)
            let eventKey = event.eventIdentifier
            func calendarItem() async throws -> AgendaItem {
                let items = try await AgendaStore.load(
                    .calendar, store: store, range: .day, date: date, completed: false)
                guard let value = items.first(where: { $0.key == eventKey && $0.calendar == events.title })
                else {
                    throw BotError("The local calendar did not return the new event.")
                }
                return value
            }
            let first = try await calendarItem()
            let editing = try AgendaStore.calendarEvent(first, in: store)
            editing.title = "Trail planning"
            try store.save(editing, span: .thisEvent, commit: true)
            let changed = try await calendarItem()
            guard changed.title == "Trail planning", (try? AgendaStore.calendarEvent(first, in: store)) == nil
            else {
                throw BotError("A stale event was still eligible for editing.")
            }
            try AgendaStore.remove(changed, from: .calendar, in: store)
            guard store.event(withIdentifier: first.key) == nil else { throw BotError("Event delete failed.") }

            let value = EKReminder(eventStore: store)
            value.title = "Old title"
            value.calendar = list
            try store.save(value, commit: true)
            let key = value.calendarItemIdentifier
            func task() async throws -> AgendaItem {
                let tasks = try await AgendaStore.load(
                    .reminders, store: store, range: .day, date: date, completed: true)
                guard let item = tasks.first(where: { $0.key == key && $0.calendar == list.title }) else {
                    throw BotError("The local list did not return the new reminder.")
                }
                return item
            }
            let prior = try await task()
            let updated = try AgendaStore.reminder(prior, in: store)
            updated.title = "Pack trail shoes"
            try store.save(updated, commit: true)
            let open = try await task()
            guard open.title == "Pack trail shoes", (try? AgendaStore.reminder(prior, in: store)) == nil else {
                throw BotError("A stale task was still eligible for editing.")
            }
            try AgendaStore.toggle(open, in: store)
            let checked = try await task()
            guard checked.completed else { throw BotError("Reminder completion did not persist.") }
            try AgendaStore.toggle(checked, in: store)
            let reopened = try await task()
            guard !reopened.completed else { throw BotError("Reminder did not reopen.") }
            try AgendaStore.remove(reopened, from: .reminders, in: store)
            guard store.calendarItem(withIdentifier: key) == nil else {
                throw BotError("Reminder delete failed.")
            }

            let person = CNMutableContact()
            person.givenName = "Robin"
            person.familyName = "Example"
            person.birthday = DateComponents(month: 5, day: 8)
            person.emailAddresses = [CNLabeledValue(label: CNLabelWork, value: "robin@example.org")]
            let details = ContactChoice(person)
            guard details.fields.count == 2, let chat = app.state.primaryID else {
                throw BotError("Couldn’t read the synthetic contact.")
            }
            let text = try SelectedDetails.adding([changed.line, reopened.line, details.name], to: "")
            app.editDraft(chat) { $0 = Draft(text: "Plan my day", phoneData: text) }
        }
    }
#endif
