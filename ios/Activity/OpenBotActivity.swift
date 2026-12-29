import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

private typealias Context = ActivityViewContext<BotActivity>

private struct Meter: View {
    let context: Context
    var body: some View {
        Image(systemName: context.isStale ? "pause.fill" : context.state.phase.symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.mint)
            .accessibilityLabel(context.state.phase.rawValue)
    }
}

private struct Elapsed: View {
    let context: Context
    var body: some View {
        Text(context.attributes.since, style: .timer)
            .font(.system(.caption, design: .rounded).weight(.semibold))
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .foregroundStyle(.mint)
            .frame(width: 45)
    }
}

private struct Controls: View {
    let context: Context

    private var label: String {
        switch context.attributes.mode {
        case .dictation: "Cancel"
        case .voice: "End"
        case .reply: "Stop"
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            Button(intent: EndBotActivity(context.attributes.token)) {
                Label(label, systemImage: context.attributes.mode == .voice ? "phone.down.fill" : "xmark")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(.red)
            .accessibilityLabel(label)
            .accessibilityIdentifier("live.end")
            if context.attributes.mode == .dictation && context.state.canSend && !context.isStale {
                Button(intent: SendBotDictation(context.attributes.token)) {
                    Label("Send", systemImage: "arrow.up")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.blue)
                .accessibilityLabel("Send")
                .accessibilityHint("Send the current dictation to the on-device bot")
                .accessibilityIdentifier("live.send")
            }
        }
    }
}

@main
struct OpenBotActivities: WidgetBundle {
    var body: some Widget {
        OpenBotActivity()
        TimerActivity()
    }
}

struct OpenBotActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BotActivity.self) { context in
            VStack(spacing: 14) {
                HStack(spacing: 11) {
                    Meter(context: context)
                        .frame(width: 34, height: 34).background(.mint.opacity(0.12), in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(context.attributes.mode.rawValue).font(.headline)
                        Text(context.isStale ? "Open Bot paused" : context.state.phase.rawValue)
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Elapsed(context: context)
                }
                Controls(context: context)
            }
            .padding(16)
            .foregroundStyle(.white)
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(.white)
            .widgetURL(context.attributes.link)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack {
                        Meter(context: context)
                        Text(context.attributes.mode.rawValue).font(.subheadline.weight(.semibold))
                    }
                    .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Elapsed(context: context).padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        Text(context.isStale ? "Open Bot paused" : context.state.phase.rawValue)
                            .foregroundStyle(.secondary).font(.subheadline)
                        Controls(context: context)
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                Meter(context: context)
            } compactTrailing: {
                Elapsed(context: context)
            } minimal: {
                Meter(context: context)
            }
            .keylineTint(.mint)
            .widgetURL(context.attributes.link)
        }
    }
}
