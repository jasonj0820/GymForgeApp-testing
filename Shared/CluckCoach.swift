import Foundation

/// MK11.1: Sergeant Cluck as your coach during a workout: the plans you accepted that apply today, and (MK29) what he
/// says after each set.
public enum CluckCoach {
    /// Accepted, unresolved coaching from the last 8 weeks that names an exercise in today's session
    /// (or a light session, if today is one).
    public static func reminders(for state: ActiveWorkoutState, suggestions: [CoachSuggestion], now: Date = .now) -> [String] {
        let keys = Set(state.routine.exercises.map(\.exercise.historyKey))
        return suggestions
            .filter { !$0.resolved && $0.acceptedAt >= now.addingTimeInterval(-56 * 86_400) }
            .filter { suggestion in
                if let key = suggestion.exerciseKey { return keys.contains(key) }
                return suggestion.kind == .deload && state.deload
            }
            .sorted { $0.acceptedAt > $1.acceptedAt }
            .prefix(2)
            .map { "You agreed: \($0.text)" }
    }

    /// MK29: after a set, on the iPhone's rest bar and the Watch's rest screen: how it went against last time, then what's
    /// next (or what to change, when it went clearly better or worse than planned).
    public static func afterSet(state: ActiveWorkoutState, logs: [WorkoutLog]) -> String? {
        guard let last = state.lastLoggedSet,
              let done = state.completedSets.first(where: { $0.value.contains { $0.id == last.id } }),
              let exercise = state.exerciseDefinition(id: done.key), !exercise.isCardio,
              let index = done.value.firstIndex(where: { $0.id == last.id }) else { return nil }
        var said: [String] = []
        let before = state.previousLog(for: exercise, logs: logs)?.sets ?? []
        if last.isPR == true {
            said.append("New best.")
        } else if index < before.count, abs(before[index].weightKg - last.weightKg) < 0.01 {
            let more = last.reps - before[index].reps
            said.append(more > 0 ? "\(more) more than last time." : more == 0 ? "Same as last time." : "\(-more) fewer than last time.")
        }
        if let item = state.currentItem, !state.isComplete {
            let plan = state.setPlan(for: item, logs: logs)
            let next = targetText(item.exercise, plan.target(at: state.sets(for: item).count))
            if item.exercise.id != exercise.id {
                said.append("Next: \(item.exercise.name)\(next.isEmpty ? "" : ", \(next)").")
            } else if let note = plan.adjustment, note.lowercased().contains("set \(index + 1) ") {
                said.append(note)   // what this set changed
            } else if !next.isEmpty {
                said.append("Next: \(next).")
            }
        }
        return said.isEmpty ? nil : said.joined(separator: " ")
    }

    /// "80 kg × 8, ~2 reps left"
    static func targetText(_ exercise: ExerciseDefinition, _ target: SetTarget?) -> String {
        guard let target, !exercise.isCardio else { return exercise.isCardio ? "\(exercise.cardioMinutes) min" : "" }
        var text = target.weightKg > 0 ? "\(exercise.formatLoad(target.weightKg)) × \(target.reps)" : "\(target.reps) reps"
        if let rir = target.rir { text += ", \(EffortTarget.text(rir))" }
        return text
    }
}
