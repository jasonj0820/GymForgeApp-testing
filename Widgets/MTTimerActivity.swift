import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// MK17: the More Training timer on the Lock Screen, Dynamic Island and Watch Smart Stack.
// Discreet on purpose: it only ever says "Timer", "Work" or "Rest", never what the session is.
// Compiled into the iPhone app AND the widget extension.

struct MTTimerAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// "Timer", "Work · 2 of 3", "Rest".
        var label: String
        /// Counting down to the end of this phase, or to an open timer's time limit.
        var countdownTo: Date?
        /// Open timer: when it started (counts up once the limit is passed, or if there is none).
        var countUpFrom: Date?
        /// Set while paused: seconds left in the phase.
        var pausedRemaining: Double?
        /// "Then rest 2:00" / "Then work, round 3".
        var next: String?
        /// Intervals: when the whole program ends.
        var endsAt: Date?
        var isInterval: Bool
        /// MK20.5: a stamina run (goal countdown → count-up, cool-downs). Still shown only as "Timer".
        var stamina: Bool? = nil
        /// MK20.6.1: the step's name, for the More Training widget only (never drawn on the Lock Screen
        /// card). Lets the widget work from the Live Activity when the App Group isn't available.
        var widgetTitle: String? = nil
        /// MK20.7: the timer has ended (sent just before the card is taken down, so the widget lets go too).
        var finished: Bool? = nil
        /// MK22.1: what to do in this step ("Clamp set 1 · Vacuum −8 inHg…"), for the More Training widget
        /// only. Like the title, it's never drawn on the Lock Screen card or the Dynamic Island.
        var widgetCue: String? = nil
        /// MK22.1: a button was pressed but the timer couldn't be reached (the iPhone is locked and iOS had
        /// closed the app) — the card says to open the app.
        var needsApp: Bool? = nil
    }
    var startedAt: Date

    /// "4:12".
    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct MTTimerLiveActivity: Widget {
    /// Opens the app (More Training stays unlocked while a timer runs).
    static let openURL = URL(string: "gymforge://mt")!

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MTTimerAttributes.self) { context in
            // MK20.7: runs inside the widget extension each time the card updates — passes the timer on
            // to the More Training widget when there's no shared storage.
            let _ = MTWidgetRelay.note(context.state)
            MTTimerLockScreen(state: context.state, stale: context.isStale)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .widgetURL(Self.openURL)
        } dynamicIsland: { context in
            let state = context.state
            let stale = context.isStale
            MTWidgetRelay.note(state)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(MTTimerLockScreen.title(state, stale: stale), systemImage: MTTimerLockScreen.symbol(state, filled: false))
                        .font(.caption.bold())
                        .foregroundStyle(.indigo)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    MTTimerClock(state: state, stale: stale)
                        .font(.title2.bold().monospacedDigit())
                        .frame(width: 90, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        if let detail = MTTimerLockScreen.detail(state, stale: stale) {
                            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        // MK22.1: press and hold the island, then Cool down / Resume (stamina) or Pause / Skip.
                        MTTimerButtons(state: state)
                    }
                }
            } compactLeading: {
                Image(systemName: MTTimerLockScreen.symbol(state, filled: false)).foregroundStyle(.indigo)
            } compactTrailing: {
                MTTimerClock(state: state, stale: stale)
                    .font(.caption.monospacedDigit())
                    .frame(width: 46)
            } minimal: {
                MTTimerClock(state: state, stale: stale)
                    .font(.caption2.monospacedDigit())
            }
            .widgetURL(Self.openURL)
            .keylineTint(.indigo)
        }
    }
}

/// Countdown, count-up, or a frozen time while paused.
struct MTTimerClock: View {
    let state: MTTimerAttributes.ContentState
    let stale: Bool

    var body: some View {
        if let paused = state.pausedRemaining {
            Text(MTTimerAttributes.clock(paused))
        } else if !stale, let end = state.countdownTo {
            Text(timerInterval: min(Date.now, end)...end, countsDown: true)
        } else if state.isInterval, let ends = state.endsAt, ends > .now {
            // The phase ended while the app was asleep: show time left in the whole program.
            Text(timerInterval: Date.now...ends, countsDown: true)
        } else if let from = state.countUpFrom {
            Text(timerInterval: from...from.addingTimeInterval(24 * 3600), countsDown: false)
        } else if state.stamina == true {
            Text("Go")   // cool-down finished while the app was asleep
        } else {
            Text("Done")
        }
    }

}

struct MTTimerLockScreen: View {
    let state: MTTimerAttributes.ContentState
    let stale: Bool

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: Self.symbol(state, filled: true))
                    .font(.title)
                    .foregroundStyle(.indigo)
                VStack(alignment: .leading, spacing: 3) {
                    Text(Self.title(state, stale: stale)).font(.headline)
                    if let detail = Self.detail(state, stale: stale) {
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                MTTimerClock(state: state, stale: stale)
                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    .frame(maxWidth: 130, alignment: .trailing)
            }
            MTTimerButtons(state: state)   // MK22.1
        }
        .padding(14)
    }

    /// The timer symbol; a pause symbol while an interval is paused or a stamina run is cooling down.
    static func symbol(_ state: MTTimerAttributes.ContentState, filled: Bool) -> String {
        let paused = state.pausedRemaining != nil || (state.stamina == true && state.label == "Cool-down")
        return paused ? (filled ? "pause.circle.fill" : "pause.fill") : "timer"
    }

    static func title(_ state: MTTimerAttributes.ContentState, stale: Bool) -> String {
        guard stale, state.pausedRemaining == nil else { return state.label }
        if state.stamina == true { return state.label == "Cool-down" ? "Cool-down over" : "Goal reached" }
        return state.isInterval ? "Next step" : "Limit reached"
    }

    static func detail(_ state: MTTimerAttributes.ContentState, stale: Bool) -> String? {
        if state.needsApp == true { return "Open the app to control the timer" }
        if state.pausedRemaining != nil { return "Paused" }
        if stale, state.stamina == true {
            return state.label == "Cool-down" ? "Resume when you're ready" : "Keep going or finish"
        }
        if stale { return state.isInterval ? "Open the app to see where you're at" : "Stop when you're ready" }
        if let next = state.next { return next }
        return state.endsAt.map { "Ends \($0.formatted(date: .omitted, time: .shortened))" }
    }
}

/// MK22.1: the timer's buttons on the Lock Screen card and in the expanded Dynamic Island. Stamina gets
/// Cool down / Resume, an interval program Pause / Resume and Skip. They run inside the app, like the
/// widget's buttons, so they work while you're in another app.
struct MTTimerButtons: View {
    let state: MTTimerAttributes.ContentState

    var body: some View {
        let controls = MTWidgetStore.cardControls(for: state)
        if !controls.isEmpty {
            HStack(spacing: 8) {
                ForEach(controls, id: \.self) { control in
                    Button(intent: MTWidgetControlIntent(MTWidgetAction(rawValue: control.action) ?? .pause)) {
                        Label(control.label, systemImage: control.icon)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(.white.opacity(0.16), in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(control.label)
                }
            }
        }
    }
}

// MARK: - More Training widget (MK20.6): shared between the app and the widget extension

/// What the More Training widget shows, written by the app to the App Group on every More Training save.
/// Unlike the Live Activity it names the step (e.g. "HTE + NIR") — the widget is opt-in, you add it yourself.
struct MTWidgetSnapshot: Codable, Equatable {
    enum Kind: String, Codable { case interval, timed, stamina }

    /// One stretch of the timeline: from `date`, show this.
    struct Step: Codable, Equatable {
        var date: Date
        var title: String
        var state: MTTimerAttributes.ContentState
    }

    struct Control: Codable, Equatable, Hashable {
        var action: String      // MTWidgetAction raw value
        var label: String
        var icon: String
    }

    var kind: Kind
    /// Program name ("NIR + PAC"), if any.
    var program: String?
    /// Now, then each upcoming phase (intervals) or the goal / cool-down end (stamina).
    var steps: [Step]
    /// After this the timer is over (show the quote again). nil = open-ended.
    var endsAt: Date?
    var controls: [Control]
    /// A button was tapped but the app had been closed by iOS — open it to carry on.
    var needsApp: Bool = false
}

enum MTWidgetAction: String {
    case pause, skip, next, coolDown, resume, finish, stop
}

enum MTWidgetStore {
    static let kind = "MoreTrainingTimer"
    private static let key = "mt.widget.snapshot"

    /// What the widget should show: the App Group snapshot, or — if the App Group isn't shared (some
    /// sideloading tools drop it) — one built from the running More Training Live Activity.
    static func current(now: Date = .now) -> MTWidgetSnapshot? {
        if let saved = load(), saved.endsAt.map({ $0 > now }) ?? true { return saved }
        guard SharedGroup.id == nil else { return nil }   // shared storage works: the app's word is final
        if let relayed = MTWidgetRelay.load(now: now) {
            return fromLiveActivity(relayed, staleDate: relayed.countdownTo, now: now)
        }
        guard let activity = Activity<MTTimerAttributes>.activities.first(where: { [.active, .stale].contains($0.activityState) }),
              activity.content.state.finished != true else {
            return nil
        }
        return fromLiveActivity(activity.content.state, staleDate: activity.content.staleDate, now: now)
    }

    static func fromLiveActivity(_ state: MTTimerAttributes.ContentState, staleDate: Date?, now: Date) -> MTWidgetSnapshot {
        let title = state.widgetTitle ?? "Timer"
        let paused = state.pausedRemaining != nil
        var steps = [MTWidgetSnapshot.Step(date: now, title: title, state: state)]
        if !paused, let stale = staleDate ?? state.countdownTo, stale > now {
            // What to show once this phase is over, until the app updates it.
            var later = state
            later.countdownTo = nil
            if state.isInterval {
                later.label = "Next step"
                later.next = "Open the app to see where you're at"
                later.widgetCue = nil
            } else if state.stamina == true {
                let cooling = state.label == "Cool-down"
                later.label = cooling ? "Cool-down over" : "Goal reached"
                later.widgetCue = cooling ? "Cool-down over\nTap Resume when you're ready." : "Goal reached\nKeep going, or finish."
            } else {
                later.label = "Limit reached"
            }
            steps.append(.init(date: stale, title: title, state: later))
        }
        let kind: MTWidgetSnapshot.Kind = state.isInterval ? .interval : (state.stamina == true ? .stamina : .timed)
        return MTWidgetSnapshot(kind: kind, program: nil, steps: steps, endsAt: state.isInterval ? state.endsAt : nil,
                                controls: controls(for: state), needsApp: state.needsApp == true)
    }

    /// The widget's buttons for a timer in this state.
    static func controls(for state: MTTimerAttributes.ContentState) -> [MTWidgetSnapshot.Control] {
        typealias Control = MTWidgetSnapshot.Control
        if state.isInterval {
            return [state.pausedRemaining != nil
                        ? Control(action: MTWidgetAction.resume.rawValue, label: "Resume", icon: "play.fill")
                        : Control(action: MTWidgetAction.pause.rawValue, label: "Pause", icon: "pause.fill"),
                    Control(action: MTWidgetAction.skip.rawValue, label: state.label == "Rest" ? "Skip rest" : "Skip", icon: "forward.fill"),
                    Control(action: MTWidgetAction.next.rawValue, label: "Next", icon: "forward.end.fill")]
        }
        if state.stamina == true {
            return [state.label == "Cool-down" ? Control(action: MTWidgetAction.resume.rawValue, label: "Resume", icon: "play.fill")
                                               : Control(action: MTWidgetAction.coolDown.rawValue, label: "Cool down", icon: "pause.fill"),
                    Control(action: MTWidgetAction.finish.rawValue, label: "Finish", icon: "checkmark")]
        }
        return [Control(action: MTWidgetAction.stop.rawValue, label: "Stop", icon: "stop.fill")]
    }

    /// MK22.1: the buttons on the Lock Screen card and the Dynamic Island — only the ones that are safe to
    /// hit by accident. Stamina: Cool down / Resume. Intervals: Pause / Resume and Skip (the app can undo a
    /// skip). Finishing or stopping a session stays in the app and on the widget.
    static func cardControls(for state: MTTimerAttributes.ContentState) -> [MTWidgetSnapshot.Control] {
        guard state.finished != true, state.needsApp != true else { return [] }
        if state.isInterval { return Array(controls(for: state).prefix(2)) }
        if state.stamina == true { return Array(controls(for: state).prefix(1)) }
        return []
    }

    static func load() -> MTWidgetSnapshot? {
        guard let data = CluckStore.defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(MTWidgetSnapshot.self, from: data)
    }

    private static let heartbeatKey = "mt.widget.heartbeat"

    /// When the widget last built its timeline (written by the widget, read by More Training → Settings).
    static var widgetLastSeen: Date? { CluckStore.defaults.object(forKey: heartbeatKey) as? Date }
    static func widgetCheckedIn() {
        if SharedGroup.id != nil { CluckStore.defaults.set(Date(), forKey: heartbeatKey) }
    }

    /// Saves (nil clears) and reloads the widget — only when something actually changed.
    static func save(_ snapshot: MTWidgetSnapshot?) {
        guard snapshot != load() else { return }
        if let snapshot, let data = try? JSONEncoder().encode(snapshot) {
            CluckStore.defaults.set(data, forKey: key)
        } else {
            CluckStore.defaults.removeObject(forKey: key)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }
}

/// The widget's Pause / Skip / Next buttons. A LiveActivityIntent, so iOS runs it inside the app (where
/// More Training's timer lives), not in the widget extension.
struct MTWidgetControlIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Timer control"
    static var isDiscoverable = false

    @Parameter(title: "Action") var action: String

    init() {}
    init(_ action: MTWidgetAction) { self.action = action.rawValue }

    func perform() async throws -> some IntentResult {
        await MTWidgetControl.run(action)
        return .result()
    }
}

/// Set by the app at launch; does nothing in the widget extension.
@MainActor
enum MTWidgetControl {
    static var handler: (@MainActor (MTWidgetAction) async -> Void)?

    static func run(_ raw: String) async {
        guard let action = MTWidgetAction(rawValue: raw) else { return }
        await handler?(action)
    }
}

/// MK20.7: the timer handed from the Live Activity to the More Training widget, inside the widget
/// extension. The Lock Screen card and the widget are drawn by the same extension, so this needs no
/// App Group — it's the fallback for installs where the shared storage isn't available.
enum MTWidgetRelay {
    private static let stateKey = "mt.relay.state"
    private static let savedKey = "mt.relay.savedAt"
    private static var isExtension: Bool { Bundle.main.bundleURL.pathExtension == "appex" }

    /// Called while drawing the Live Activity. Saves the state and refreshes the widget when it changed.
    static func note(_ state: MTTimerAttributes.ContentState) {
        guard isExtension, SharedGroup.id == nil else { return }
        let defaults = UserDefaults.standard
        if state.finished == true {
            guard defaults.data(forKey: stateKey) != nil else { return }
            defaults.removeObject(forKey: stateKey)
        } else {
            guard let data = try? JSONEncoder().encode(state), data != defaults.data(forKey: stateKey) else { return }
            defaults.set(data, forKey: stateKey)
            defaults.set(Date(), forKey: savedKey)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: MTWidgetStore.kind)
    }

    /// The relayed timer, unless it's finished or too old to trust (the app never got to say it ended).
    static func load(now: Date) -> MTTimerAttributes.ContentState? {
        let defaults = UserDefaults.standard
        guard isExtension, let data = defaults.data(forKey: stateKey),
              let state = try? JSONDecoder().decode(MTTimerAttributes.ContentState.self, from: data),
              let saved = defaults.object(forKey: savedKey) as? Date else { return nil }
        let expires: Date
        if state.isInterval, state.pausedRemaining == nil, let end = state.endsAt ?? state.countdownTo {
            expires = end                                // a running program is over when it's over
        } else {
            expires = saved.addingTimeInterval(6 * 3600)   // paused / open timers: give up after 6 hours
        }
        return expires > now ? state : nil
    }
}
