import SwiftUI

/// Sergeant Cluck on Today, above the week row. Re-checks every minute so he turns
/// angry at 5:10pm while the app is open too.
struct CluckBanner: View {
    let snapshot: CluckSnapshot
    /// MK26: with the reason you gave.
    let onSnooze: (String) -> Bool
    @State private var askReason = false
    @State private var snoozeReply: String?
    @State private var snoozeReplyDay: Date?

    var body: some View {
        TimelineView(.everyMinute) { context in
            let state = CluckEngine.evaluate(snapshot, at: context.date)
            // MK26: two days without More training and he's angry, whatever the gym week looks like.
            let missed = moreTrainingMissed(at: context.date)
            let mood: CluckMood = missed != nil && ![.furious, .doomed].contains(state.mood) ? .furious : state.mood
            HStack(alignment: .center, spacing: 12) {
                CluckView(mood: mood, animated: true)
                    .frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("Sergeant Cluck").font(.caption.bold())
                        Text((mood == state.mood ? state.title : mood.title).uppercased())
                            .font(.caption2.bold())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(mood.tint.opacity(0.3)))
                    }
                    Text(reply(on: context.date) ?? CluckEngine.line(state, at: context.date))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    if let missed {
                        Label(MoreTrainingWatch.line(daysMissed: missed), systemImage: "flame.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CluckMood.furious.tint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // MK11: his read on your gym pattern (missed weekdays, gaps, shrinking sessions).
                    if let pattern = state.patternLine, state.mood != .suspicious {
                        Label(pattern, systemImage: "binoculars.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if showsSnooze(state) {
                        Button("Not today (1 per week)") { askReason = true }   // MK26: why, first
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                        .tint(state.mood.tint)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(mood.tint.opacity(0.12)))
        }
        .sheet(isPresented: $askReason) {
            SkipReasonSheet(question: "Not today? Why not?") { reason in
                snoozeReply = onSnooze(reason)
                    ? "Fine. Noted: \"\(reason)\". I'll judge it on Sunday."
                    : "You already used this week's snooze. Reason noted anyway. Gym."
                snoozeReplyDay = .now
            }
        }
    }

    /// MK26: the dates More Training keeps outside its vault (sessions, and days not to push it).
    private func moreTrainingMissed(at date: Date) -> Int? {
        func dates(_ key: String) -> [Date] {
            (UserDefaults.standard.array(forKey: key) as? [Double] ?? []).map { Date(timeIntervalSince1970: $0) }
        }
        return MoreTrainingWatch.daysMissed(days: dates(MTVault.daysKey), holds: dates(MTVault.holdDaysKey), at: date)
    }

    /// The snooze reply only shows on the day you snoozed.
    private func reply(on date: Date) -> String? {
        guard let snoozeReply, let day = snoozeReplyDay, Calendar.current.isDate(day, inSameDayAs: date) else { return nil }
        return snoozeReply
    }

    private func showsSnooze(_ state: CluckState) -> Bool {
        state.snoozeAvailable && [.watching, .annoyed, .furious, .doomed, .suspicious].contains(state.mood)
    }
}
