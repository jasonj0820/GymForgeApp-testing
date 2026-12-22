#if os(iOS)
import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit
#if canImport(AlarmKit)
import AlarmKit
#endif

// MK28: step timers ring like the Clock app's (AlarmKit, iOS 26.1). iOS shows the alarm itself; this file has its
// buttons and draws the countdown on the Lock Screen and in the Dynamic Island. AlarmKit needs that countdown to exist:
// without it iOS may drop the alarm. Compiled into the iPhone app AND the widget extension.

/// A button on the alarm or its countdown. A LiveActivityIntent, so iOS runs it inside the app (where the timer lives).
struct TimerAlarmIntent: LiveActivityIntent {
    enum Action: String { case done, again, pause, resume }

    static var title: LocalizedStringResource = "Timer button"
    static var isDiscoverable = false

    @Parameter(title: "Timer") var alarmID: String
    @Parameter(title: "Button") var action: String

    init() {}
    init(_ action: Action, _ id: UUID) {
        alarmID = id.uuidString
        self.action = action.rawValue
    }

    func perform() async throws -> some IntentResult {
        await TimerAlarmControl.press(action, alarmID)
        return .result()
    }
}

/// Set by the app at launch; does nothing in the widget extension.
@MainActor
enum TimerAlarmControl {
    static var handler: (@MainActor (TimerAlarmIntent.Action, UUID) async -> Void)?
    static func press(_ action: String, _ id: String) async {
        guard let action = TimerAlarmIntent.Action(rawValue: action), let id = UUID(uuidString: id) else { return }
        await handler?(action, id)
    }
}

#if canImport(AlarmKit)
@available(iOS 26.1, *)
struct TimerAlarmMetadata: AlarmMetadata {
    var title: String
}

@available(iOS 26.1, *)
struct TimerAlarmLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<TimerAlarmMetadata>.self) { context in
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(Self.title(context.attributes), systemImage: "timer")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                    TimerAlarmClock(mode: context.state.mode).font(.title.bold().monospacedDigit())
                }
                Spacer(minLength: 8)
                TimerAlarmButtons(state: context.state)
            }
            .padding(16)
            .activityBackgroundTint(Color.black.opacity(0.75))
            .activitySystemActionForegroundColor(.orange)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(Self.title(context.attributes), systemImage: "timer")
                        .font(.caption.bold())
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TimerAlarmClock(mode: context.state.mode)
                        .font(.title2.bold().monospacedDigit())
                        .frame(width: 90, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    TimerAlarmButtons(state: context.state)
                }
            } compactLeading: {
                Image(systemName: "timer").foregroundStyle(.orange)
            } compactTrailing: {
                TimerAlarmClock(mode: context.state.mode)
                    .font(.caption.monospacedDigit())
                    .frame(width: 50)
            } minimal: {
                Image(systemName: "timer").foregroundStyle(.orange)
            }
            .keylineTint(.orange)
        }
    }

    private static func title(_ attributes: AlarmAttributes<TimerAlarmMetadata>) -> String {
        (attributes.metadata as TimerAlarmMetadata?)?.title ?? "Timer"
    }
}

/// Counting down, frozen while paused, or over.
@available(iOS 26.1, *)
private struct TimerAlarmClock: View {
    let mode: AlarmPresentationState.Mode

    var body: some View {
        switch mode {
        case .countdown(let running):
            Text(timerInterval: min(Date.now, running.fireDate)...running.fireDate, countsDown: true)
        case .paused(let paused):
            Text(MTTimerAttributes.clock(paused.totalCountdownDuration - paused.previouslyElapsedDuration)).foregroundStyle(.secondary)
        default:
            Text("Time's up")
        }
    }
}

@available(iOS 26.1, *)
private struct TimerAlarmButtons: View {
    let state: AlarmPresentationState

    var body: some View {
        HStack(spacing: 10) {
            switch state.mode {
            case .countdown: button("pause.fill", "Pause", .pause)
            case .paused: button("play.fill", "Resume", .resume)
            default: EmptyView()
            }
            button("checkmark", "Done", .done)
        }
    }

    private func button(_ icon: String, _ label: String, _ action: TimerAlarmIntent.Action) -> some View {
        Button(intent: TimerAlarmIntent(action, state.alarmID)) {
            Image(systemName: icon).font(.body.bold()).frame(width: 40, height: 40)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .tint(action == .done ? .green : .orange)
        .accessibilityLabel(label)
    }
}
#endif
#endif
