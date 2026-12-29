import ActivityKit
import AlarmKit
import AppIntents
import SwiftUI
import WidgetKit

private typealias TimerContext = ActivityViewContext<AlarmAttributes<TimerMetadata>>

private struct Remaining: View {
    let context: TimerContext

    var body: some View {
        Group {
            switch context.state.mode {
            case .countdown(let countdown):
                Text(
                    timerInterval: min(countdown.startDate, countdown.fireDate)...countdown.fireDate,
                    countsDown: true
                ).monospacedDigit()
            case .paused(let pause):
                let seconds = max(0, pause.totalCountdownDuration - pause.previouslyElapsedDuration)
                Text(Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))).monospacedDigit()
            case .alert: Text("Done")
            @unknown default: Text("Timer")
            }
        }
        .lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(.orange)
    }
}

private struct TimerAction: View {
    let context: TimerContext

    var body: some View {
        switch context.state.mode {
        case .countdown:
            Button(intent: ControlBotTimer(id: context.state.alarmID, resume: false)) {
                Label("Pause", systemImage: "pause.fill")
            }.buttonStyle(.bordered).tint(.orange)
            cancel
        case .paused:
            Button(intent: ControlBotTimer(id: context.state.alarmID, resume: true)) {
                Label("Resume", systemImage: "play.fill")
            }.buttonStyle(.bordered).tint(.green)
            cancel
        default: EmptyView()
        }
    }

    private var cancel: some View {
        Button(intent: CancelBotTimer(id: context.state.alarmID)) {
            Label("Cancel timer", systemImage: "xmark")
        }.buttonStyle(.bordered).tint(.gray)
    }
}

struct TimerActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<TimerMetadata>.self) { context in
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: context.attributes.metadata?.title ?? "Open Bot")
                        .font(.subheadline.weight(.medium)).lineLimit(1)
                    Remaining(context: context).font(.title.bold())
                }
                Spacer()
                HStack { TimerAction(context: context) }.labelStyle(.iconOnly)
            }
            .padding(18)
            .foregroundStyle(.white)
            .activityBackgroundTint(.black)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "timer").foregroundStyle(.orange).font(.title2)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    HStack { TimerAction(context: context) }.labelStyle(.iconOnly)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(verbatim: context.attributes.metadata?.title ?? "Timer")
                        .lineLimit(1).font(.subheadline.bold())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Remaining(context: context).font(.title.bold())
                        .multilineTextAlignment(.center).padding(.bottom, 4)
                }
            } compactLeading: {
                Image(systemName: "timer").foregroundStyle(.orange)
            } compactTrailing: {
                Remaining(context: context).font(.caption).frame(width: 56)
            } minimal: {
                Image(systemName: "timer").foregroundStyle(.orange)
            }
            .keylineTint(.orange)
        }
    }
}
