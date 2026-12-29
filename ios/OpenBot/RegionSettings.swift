import SwiftUI

struct RegionSettings: View {
    @Environment(Workshop.self) private var app
    @State private var chooseZone = false
    @State private var problem: String?

    private func setting<Value>(_ path: WritableKeyPath<BotRegion, Value>) -> Binding<Value> {
        Binding(get: { app.state.region[keyPath: path] }) { next in
            do {
                try app.change {
                    var value = $0.region
                    value[keyPath: path] = next
                    $0.botRegion = value
                }
            } catch { problem = error.localizedDescription }
        }
    }

    var body: some View {
        Form {
            Section {
                Picker("Language", selection: setting(\.languageID)) {
                    Text("Automatic").tag(String?.none)
                    ForEach(BotRegion.languages, id: \.self) { language in
                        Text(Locale.current.localizedString(forIdentifier: language) ?? language)
                            .tag(String?.some(language))
                    }
                }
                .pickerStyle(.navigationLink)
                .accessibilityIdentifier("region.language")
            } header: {
                Text("Replies and voice")
            } footer: {
                Text(
                    "Automatic lets the bot follow your conversation and uses this iPhone’s language for speech. Other languages depend on model support and installed speech assets."
                )
            }

            Section {
                Button {
                    chooseZone = true
                } label: {
                    LabeledContent("Time zone", value: app.state.region.label)
                }.accessibilityIdentifier("region.zone")
                TimelineView(.everyMinute) { timeline in
                    Text(app.state.region.zone.identifier.replacingOccurrences(of: "_", with: " "))
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Text(timeline.date, format: .dateTime.weekday(.wide).month().day().hour().minute())
                        .environment(\.timeZone, app.state.region.zone)
                        .environment(\.locale, app.state.region.locale)
                        .monospacedDigit().accessibilityIdentifier("region.now")
                }
            } footer: {
                Text(
                    "New routines use this zone by default. Saved schedules keep their current zones. Ask for the time in a city or try /date for a local answer."
                )
            }

            Section {
                Toggle("Include date and time in prompts", isOn: setting(\.includeTime))
                    .accessibilityIdentifier("region.context")
            } footer: {
                Text(
                    "When on, bot prompts include the current weekday, date, time and UTC offset. Connected models also receive this information. Your city and location aren’t included."
                )
            }
        }
        .navigationTitle("Language & time").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $chooseZone) {
            RoutineZone(selection: setting(\.timeZoneID))
        }
        .problem($problem)
    }
}
