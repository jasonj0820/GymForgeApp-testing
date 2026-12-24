import HealthKit
import SwiftUI

/// Throwaway: plays the scale and the Watch. "write" saves a weigh-in and last night, "read" lists the workouts in Health.
@main
struct Host: App {
    @State private var status = "…"
    var body: some Scene { WindowGroup { Text(status).task { status = await run() } } }

    static func log(_ text: String) {
        let line = Date.now.formatted(.dateTime.hour().minute().second()) + "  host  " + text + "\n"
        if let file = FileHandle(forWritingAtPath: "/tmp/healthtest/log.txt") { file.seekToEndOfFile(); file.write(Data(line.utf8)); try? file.close() }
    }

    func run() async -> String {
        let store = HKHealthStore()
        let quantities: [HKQuantityTypeIdentifier] = [.bodyMass, .bodyFatPercentage, .restingHeartRate, .heartRateVariabilitySDNN]
        let share: Set<HKSampleType> = Set(quantities.map { HKQuantityType($0) } + [HKCategoryType(.sleepAnalysis)])
        do {
            try await store.requestAuthorization(toShare: share, read: [HKObjectType.workoutType(), HKQuantityType(.activeEnergyBurned)])
            if CommandLine.arguments.contains("write") {
                let now = Date.now
                let night = Calendar.current.startOfDay(for: now)
                func q(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ value: Double, _ at: Date) -> HKSample {
                    HKQuantitySample(type: HKQuantityType(id), quantity: HKQuantity(unit: unit, doubleValue: value), start: at, end: at)
                }
                func asleep(_ value: HKCategoryValueSleepAnalysis, _ from: Double, _ to: Double) -> HKSample {
                    HKCategorySample(type: HKCategoryType(.sleepAnalysis), value: value.rawValue, start: night.addingTimeInterval(from * 3600), end: night.addingTimeInterval(to * 3600))
                }
                try await store.save([
                    q(.bodyMass, .gramUnit(with: .kilo), 79.4, now.addingTimeInterval(-60)),
                    q(.bodyFatPercentage, .percent(), 0.182, now.addingTimeInterval(-60)),
                    q(.restingHeartRate, HKUnit.count().unitDivided(by: .minute()), 52, night.addingTimeInterval(60)),
                    q(.heartRateVariabilitySDNN, .secondUnit(with: .milli), 65, night.addingTimeInterval(60)),
                    asleep(.asleepCore, -8, -4), asleep(.asleepDeep, -4, -2.5), asleep(.asleepREM, -2.5, -0.5)
                ])
                Self.log("saved 79.4 kg, 18.2 %, 7.5 h asleep, resting 52, HRV 65")
                return "saved"
            }
            let workouts: [HKWorkout] = try await withCheckedThrowingContinuation { done in
                store.execute(HKSampleQuery(sampleType: .workoutType(), predicate: nil, limit: 10, sortDescriptors: nil) { _, samples, error in
                    if let error { done.resume(throwing: error) } else { done.resume(returning: samples as? [HKWorkout] ?? []) }
                })
            }
            for workout in workouts {
                let kcal = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? -1
                Self.log("in Health: \(workout.sourceRevision.source.name), type \(workout.workoutActivityType.rawValue), \(Int(workout.duration)) s, \(kcal) kcal")
            }
            Self.log("\(workouts.count) workout(s) in Health")
            return "read"
        } catch {
            Self.log("ERROR \(error)")
            return "\(error)"
        }
    }
}
