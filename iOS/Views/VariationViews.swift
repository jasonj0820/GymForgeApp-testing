import SwiftUI

/// MK11.3: "Today: wide grip" for the current exercise. Sessions only compare with the same variation.
struct VariationMenu: View {
    @EnvironmentObject private var store: PhoneAppStore
    let state: ActiveWorkoutState
    let item: RoutineExercise
    /// "Other…": the workout screen asks for the text (an alert can't open from inside a menu).
    let onOther: () -> Void

    private static let quick = ["Wide grip", "Narrow grip", "Neutral grip", "Close stance", "Wide stance",
                                "Paused", "Slow tempo", "Belt", "Straps"]

    var body: some View {
        let today = state.variations?[item.exercise.id]
        let last = store.lastVariation(for: item.exercise, before: state.startedAt)
        Menu {
            if let last, last != today {
                Button("Same as last time (\(last))") { store.setVariation(last, for: item) }
            }
            ForEach(Self.quick, id: \.self) { option in
                Button(option) { store.setVariation(option, for: item) }
            }
            Button("Other…", action: onOther)
            if today != nil {
                Button("Usual way (clear)", role: .destructive) { store.setVariation(nil, for: item) }
            }
        } label: {
            Label(today.map { "Variation: \($0)" } ?? "Variation (grip, stance…)", systemImage: "hand.raised.fingers.spread")
        }
    }
}
