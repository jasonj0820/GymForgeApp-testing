import SwiftUI

struct WatchHomeView: View {
    @EnvironmentObject private var store: WatchAppStore

    var body: some View {
        let today = store.todaySession
        NavigationStack {
            List {
                if let today {
                    Section { row(today.routine, label: "TODAY", brief: today.brief) }
                }
                if store.routines.isEmpty {
                    Text("Open Splitday on iPhone to sync your routines.")
                        .foregroundStyle(.secondary)
                    Button("Sync now", systemImage: "arrow.triangle.2.circlepath") { store.requestSync() }
                } else {
                    ForEach(store.routines.filter { $0.id != today?.routine.id }) { row($0) }
                }

                Section {
                    NavigationLink {
                        CardioStartView()
                    } label: {
                        Label("Run & basketball", systemImage: "figure.run")
                    }
                    NavigationLink {
                        DayfoldWatchHome()
                    } label: {
                        Label("Routine", systemImage: "checklist")
                    }
                    NavigationLink {
                        WatchSleepView()
                    } label: {
                        Label("Sleep", systemImage: "bed.double.fill")
                    }
                }

                Section {
                    Label(store.phoneReachable ? "iPhone connected" : "iPhone not reachable",
                          systemImage: store.phoneReachable ? "iphone" : "iphone.slash")
                        .foregroundStyle(store.phoneReachable ? Color.green : Color.secondary)
                    if let lastSync = store.lastSync {
                        Text("Synced \(lastSync.formatted(.relative(presentation: .named)))")
                            .foregroundStyle(.secondary)
                    }
                    if !store.routines.isEmpty {
                        Button("Sync now", systemImage: "arrow.triangle.2.circlepath") { store.requestSync() }
                    }
                }
                .font(.caption2)
            }
            .navigationTitle("Splitday")
        }
    }

    private func row(_ routine: WorkoutRoutine, label: String? = nil, brief: String? = nil) -> some View {
        Button {
            Task { await store.beginFromWatch(routine) }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                if let label { Text(label).font(.caption2.bold()).foregroundStyle(.orange) }
                Text(routine.name).font(.headline)
                Text("\(routine.exercises.count) exercises")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                // MK29.2: read it before you tap: the workout starts straight away here.
                if let brief { Text(brief).font(.caption2) }
            }
        }
        .disabled(routine.exercises.isEmpty)
    }
}
