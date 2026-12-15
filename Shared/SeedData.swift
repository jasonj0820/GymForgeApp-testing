import Foundation

public enum SeedData {
    public static var starterRoutines: [WorkoutRoutine] { [chestRoutine, backRoutine, legRoutine, lightLegRoutine] }

    private static func routine(_ name: String, _ exercises: [ExerciseDefinition]) -> WorkoutRoutine {
        WorkoutRoutine(
            name: name,
            exercises: exercises.enumerated().map { RoutineExercise(exercise: $0.element, order: $0.offset) }
        )
    }

    public static let chestRoutine: WorkoutRoutine = routine("Chest Day", [
        ExerciseDefinition(name: "Incline Machine Press", category: .chest, repMin: 8, repMax: 12, defaultSets: 3, restSeconds: 120, weightIncrementKg: 2.5),
        ExerciseDefinition(name: "Chest Press", category: .chest, repMin: 8, repMax: 12, defaultSets: 3, restSeconds: 120, weightIncrementKg: 2.5,
                           notes: "Seat so handles line up mid-chest.",
                           alternatives: [
                               ExerciseDefinition(name: "Bench Press", category: .chest, repMin: 6, repMax: 10, defaultSets: 3, restSeconds: 150, weightIncrementKg: 2.5),
                               ExerciseDefinition(name: "Incline Bench Press", category: .chest, repMin: 8, repMax: 12, defaultSets: 3, restSeconds: 120, weightIncrementKg: 2.5)
                           ]),
        ExerciseDefinition(name: "Cable Fly", category: .chest, repMin: 10, repMax: 15, defaultSets: 3, restSeconds: 90, weightIncrementKg: 2.5),
        ExerciseDefinition(name: "Lateral Raise", category: .shoulders, repMin: 12, repMax: 20, defaultSets: 3, restSeconds: 60, weightIncrementKg: 1),
        ExerciseDefinition(name: "Tricep Pushdown", category: .triceps, repMin: 10, repMax: 15, defaultSets: 3, restSeconds: 90, weightIncrementKg: 2.5)
    ])

    public static let backRoutine: WorkoutRoutine = routine("Back Day", [
        ExerciseDefinition(name: "Lat Pulldown", category: .back, repMin: 8, repMax: 12, defaultSets: 3, restSeconds: 120, weightIncrementKg: 2.5),
        ExerciseDefinition(name: "Seated Cable Row", category: .back, repMin: 8, repMax: 12, defaultSets: 3, restSeconds: 120, weightIncrementKg: 2.5),
        ExerciseDefinition(name: "Rear Delt Fly", category: .shoulders, repMin: 12, repMax: 20, defaultSets: 3, restSeconds: 60, weightIncrementKg: 1),
        ExerciseDefinition(name: "Bicep Curl", category: .biceps, repMin: 10, repMax: 15, defaultSets: 3, restSeconds: 90, weightIncrementKg: 1)
    ])

    public static let legRoutine: WorkoutRoutine = routine("Leg Day", [
        ExerciseDefinition(name: "Leg Press", category: .legs, repMin: 8, repMax: 12, defaultSets: 3, restSeconds: 150, weightIncrementKg: 5),
        ExerciseDefinition(name: "Romanian Deadlift", category: .legs, repMin: 6, repMax: 10, defaultSets: 3, restSeconds: 150, weightIncrementKg: 2.5),
        ExerciseDefinition(name: "Leg Extension", category: .legs, repMin: 10, repMax: 15, defaultSets: 3, restSeconds: 90, weightIncrementKg: 2.5),
        ExerciseDefinition(name: "Calf Raise", category: .calves, repMin: 12, repMax: 20, defaultSets: 3, restSeconds: 60, weightIncrementKg: 2.5),
        ExerciseDefinition(name: "Incline Treadmill Walk", category: .cardio, repMin: 1, repMax: 1, defaultSets: 1, restSeconds: 0, weightIncrementKg: 0, targetMinutes: 15)
    ])

    /// MK27: Sunday's light legs: single-leg strength and ankle stability, barefoot at home. No jumping: the
    /// explosive part is moving up fast, then lowering slowly. "light" in the name makes it the split's light day.
    public static let lightLegRoutine: WorkoutRoutine = routine("Legs (light)", [
        ExerciseDefinition(name: "Bulgarian Split Squat", category: .legs, repMin: 8, repMax: 12, defaultSets: 3, restSeconds: 90, weightIncrementKg: 2.5,
                           notes: "Each leg, barefoot, rear foot on the bench. Drive up fast, 3 s down. Bodyweight first, then hold plates."),
        ExerciseDefinition(name: "Single-Leg Romanian Deadlift", category: .legs, repMin: 8, repMax: 12, defaultSets: 3, restSeconds: 90, weightIncrementKg: 2.5,
                           notes: "Each leg, barefoot. Weight in the opposite hand. Slow and steady: the balance is the ankle work."),
        ExerciseDefinition(name: "Step-Up", category: .legs, repMin: 8, repMax: 12, defaultSets: 3, restSeconds: 75, weightIncrementKg: 2.5,
                           notes: "Each leg, onto the bench. Drive up fast, step down slowly (3 s). No jumping."),
        ExerciseDefinition(name: "Hip Thrust", category: .legs, repMin: 8, repMax: 12, defaultSets: 3, restSeconds: 90, weightIncrementKg: 5,
                           notes: "Smith machine. Explosive up, pause at the top, 2 s down."),
        ExerciseDefinition(name: "Single-Leg Calf Raise", category: .calves, repMin: 10, repMax: 15, defaultSets: 3, restSeconds: 60, weightIncrementKg: 2.5,
                           notes: "Each leg, barefoot off a plate's edge. Up fast, pause at the top, 3 s down."),
        ExerciseDefinition(name: "Single-Leg Balance", category: .other, repMin: 30, repMax: 60, defaultSets: 2, restSeconds: 30, weightIncrementKg: 0,
                           notes: "Reps are seconds per leg, barefoot. Too easy: eyes closed, or reach down to the floor.")
    ])

    // MK27.1: the home gym (Smith machine + cables). Chest 1 / Back 1 early in the week, Chest 2 / Back 2 later.
    // Smith lifts go up 5 kg at a time (the smallest plates are a pair of 2.5s).
    private static func smith(_ name: String, sets: Int, category: ExerciseCategory = .chest, notes: String? = nil,
                              alternatives: [ExerciseDefinition]? = nil) -> ExerciseDefinition {
        ExerciseDefinition(name: name, category: category, repMin: 6, repMax: 10, defaultSets: sets, restSeconds: 150, weightIncrementKg: 5,
                           notes: notes, alternatives: alternatives)
    }

    private static func cable(_ name: String, _ category: ExerciseCategory, sets: Int, reps: ClosedRange<Int> = 10...15,
                              notes: String? = nil, alternatives: [ExerciseDefinition]? = nil) -> ExerciseDefinition {
        ExerciseDefinition(name: name, category: category, repMin: reps.lowerBound, repMax: reps.upperBound, defaultSets: sets,
                           restSeconds: reps.lowerBound >= 10 ? 75 : 120, weightIncrementKg: 2.5, notes: notes, alternatives: alternatives)
    }

    public static let homeChest1: WorkoutRoutine = routine("Chest 1", [
        smith("Smith Machine Bench Press", sets: 4, notes: "Flat bench. The week's heavy press."),
        smith("Incline Smith Press", sets: 4, notes: "Bench at about 30°."),
        cable("Cable Lateral Raise", .shoulders, sets: 3, reps: 12...20, notes: "One arm at a time, cable from the low pulley behind you."),
        cable("Tricep Pushdown", .triceps, sets: 3)
    ])

    public static let homeBack1: WorkoutRoutine = routine("Back 1", [
        cable("Lat Pulldown", .back, sets: 4, reps: 8...12),
        cable("Seated Cable Row", .back, sets: 4, reps: 8...12),
        cable("Cable Curl", .biceps, sets: 3),
        cable("Hammer Curl", .biceps, sets: 2, notes: "Rope on the low cable.")
    ])

    public static let homeChest2: WorkoutRoutine = routine("Chest 2", [
        smith("Incline Smith Press", sets: 3, notes: "Bench at about 30°. First up today, so go heavy."),
        cable("Cable Fly", .chest, sets: 3),
        smith("Smith Seated Shoulder Press", sets: 3, category: .shoulders, notes: "Bench upright, bar just in front of your face."),
        cable("Cable Lateral Raise", .shoulders, sets: 3, reps: 12...20, notes: "One arm at a time, cable from the low pulley behind you."),
        cable("Overhead Triceps Extension", .triceps, sets: 3, notes: "Rope, facing away from the cable.")
    ])

    public static let homeBack2: WorkoutRoutine = routine("Back 2", [
        cable("Lat Pulldown", .back, sets: 3, reps: 8...12,
              alternatives: [ExerciseDefinition(name: "Assisted Pull-up", category: .back, repMin: 6, repMax: 10, defaultSets: 3,
                                                restSeconds: 120, weightIncrementKg: 0, notes: "With the resistance band, once you have it.")]),
        smith("Smith Bent-Over Row", sets: 3, category: .back, notes: "Hinge to about 45°, pull to your lower ribs."),
        cable("Face Pull", .shoulders, sets: 3, reps: 12...20, notes: "Rope at face height, pull apart to your ears."),
        cable("Hammer Curl", .biceps, sets: 3, notes: "Rope on the low cable.")
    ])

    public static var homeSplitRoutines: [WorkoutRoutine] { [homeChest1, homeBack1, homeChest2, homeBack2] }
}
