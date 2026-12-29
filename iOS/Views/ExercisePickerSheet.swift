import SwiftUI

/// MK10.1: pick an exercise — the coach's suggestions first, then the whole library (searchable,
/// by body part), or type your own. MK29.3: the ones you have in a routine come first in their body part.
struct ExercisePickerSheet: View {
    @EnvironmentObject private var store: PhoneAppStore
    @Environment(\.dismiss) private var dismiss
    let title: String
    let suggestions: [String]
    /// Mid-workout "add": also put it in the routine for next time?
    var showRoutineToggle = false
    let onPick: (_ name: String, _ alsoToRoutine: Bool) -> Void

    @State private var search = ""
    @State private var alsoToRoutine = true

    private var matches: [ExerciseProfile] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return ExerciseLibrary.all }
        let key = ExerciseLog.key(for: query)
        return ExerciseLibrary.all.filter { profile in
            profile.name.lowercased().contains(query) || ExerciseLog.key(for: profile.name) == key || profile.keywords.contains { $0.contains(query) }
                || profile.muscles.keys.contains { $0.title.lowercased().contains(query) }
        }
    }

    /// Yours, by the search text or the same exercise typed differently.
    private var mine: [ExerciseDefinition] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return store.uniqueExercises }
        let key = ExerciseLog.key(for: query)
        return store.uniqueExercises.filter { $0.historyKey == key || $0.loggedName.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let mine = mine
        let known = Set(mine.map(\.historyKey))
        let library = matches.filter { !known.contains(ExerciseLog.key(for: $0.name)) }
        List {
            if showRoutineToggle {
                Section {
                    Toggle("Also add to the routine", isOn: $alsoToRoutine)
                } footer: {
                    Text(alsoToRoutine ? "It'll be in this routine next time too." : "Just for today.")
                }
            }
            let typed = search.trimmingCharacters(in: .whitespaces)
            let typedKey = ExerciseLog.key(for: typed)
            if !typed.isEmpty, !known.contains(typedKey),
               !ExerciseLibrary.all.contains(where: { ExerciseLog.key(for: $0.name) == typedKey }) {
                Section {
                    Button {
                        pick(typed)
                    } label: {
                        Label("Use \"\(typed)\"", systemImage: "plus.circle")
                    }
                } footer: {
                    if let guess = ExerciseLibrary.profile(for: typed) {
                        Text("Coach settings from \(guess.name): \(guess.repMin)–\(guess.repMax) reps, \(guess.restSeconds / 60):\(String(format: "%02d", guess.restSeconds % 60)) rest.")
                    }
                }
            }
            if typed.isEmpty, !suggestions.isEmpty {
                Section("Coach suggests") {
                    ForEach(suggestions, id: \.self) { name in
                        row(ExerciseLibrary.profile(named: name), name: name)
                    }
                }
            }
            ForEach(ExerciseCategory.allCases) { category in
                // Typed by hand and never given a body part: by its name.
                let yours = mine.filter { ($0.category == .other ? ExerciseCategory.guess(from: $0.name) : $0.category) == category }
                let others = library.filter { $0.category == category }
                if !yours.isEmpty || !others.isEmpty {
                    Section(category.title) {
                        ForEach(yours, id: \.historyKey) { exercise in
                            Button { pick(exercise.loggedName) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(exercise.loggedName).foregroundStyle(.primary)
                                    Text("In " + store.routineNames(with: exercise).formatted(.list(type: .and)))
                                        .font(.caption)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        ForEach(others, id: \.name) { profile in row(profile, name: profile.name) }
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Search exercises or muscles")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        }
    }

    private func row(_ profile: ExerciseProfile?, name: String) -> some View {
        Button {
            pick(name)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).foregroundStyle(.primary)
                if let profile {
                    Text(profile.primaryMuscles.map(\.title).joined(separator: ", ")
                         + " · \(profile.repMin)–\(profile.repMax) reps")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func pick(_ name: String) {
        onPick(name, alsoToRoutine)
        dismiss()
    }
}

extension ExerciseLibrary {
    /// A routine's exercises under your names and the library's ("Tricep Pushdown" is "Triceps Pushdown").
    private static func usedNames(_ routine: WorkoutRoutine?) -> Set<String> {
        Set((routine?.exercises ?? []).flatMap { [$0.exercise.name, profile(for: $0.exercise.name)?.name ?? ""] }.map(ExerciseLog.key))
    }

    /// Good swaps for an exercise (from the library), not already in the routine.
    /// MK29: `home`: only what the home gym can do.
    static func swapSuggestions(for exercise: ExerciseDefinition, in routine: WorkoutRoutine?, home: Bool = false) -> [String] {
        let used = usedNames(routine)
        var names = profile(for: exercise.name)?.substitutes ?? []
        // Same main muscle, same kind of movement.
        if let info = profile(for: exercise.name), let muscle = info.primaryMuscles.first {
            names += all.filter { $0.kind == info.kind && $0.primaryMuscles.first == muscle && $0.name != info.name }.map(\.name)
        }
        var seen = Set([profile(for: exercise.name)?.name ?? ""])
        return names.compactMap { pick($0, home: home)?.name }
            .filter { !used.contains(ExerciseLog.key(for: $0)) && seen.insert($0).inserted }.prefix(6).map { $0 }
    }

    /// What a routine is missing: muscles in its body parts with no direct work, then similar exercises.
    static func addSuggestions(for routine: WorkoutRoutine?, home: Bool = false) -> [String] {
        guard let routine else { return [] }
        let used = usedNames(routine)
        var trained = Set<Muscle>()
        var areas = Set<ExerciseCategory>()
        for item in routine.exercises where !item.exercise.isCardio {
            let muscles = ExerciseLibrary.muscles(for: item.exercise.name, category: item.exercise.category)
            for (muscle, share) in muscles {
                areas.insert(muscle.category)
                if share >= 1 { trained.insert(muscle) }
            }
        }
        var names: [String] = []
        for muscle in Muscle.allCases where areas.contains(muscle.category) && !trained.contains(muscle) {
            if let pick = CoachBrain.suggestedExercise(for: muscle, home: home) { names.append(pick.name) }
        }
        for item in routine.exercises {
            names += profile(for: item.exercise.name)?.substitutes ?? []
        }
        var seen = Set<String>()
        return names.compactMap { pick($0, home: home)?.name }
            .filter { !used.contains(ExerciseLog.key(for: $0)) && seen.insert($0).inserted }.prefix(6).map { $0 }
    }
}
