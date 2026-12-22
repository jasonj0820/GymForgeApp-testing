import SwiftUI

struct RoutinesView: View {
    @EnvironmentObject private var store: PhoneAppStore
    @State private var newRoutineName = ""
    @State private var showingNewRoutine = false
    @State private var building = false
    @State private var previewing: WorkoutRoutine?
    @State private var deleting: WorkoutRoutine?

    var body: some View {
        let splitDays = store.splitDays
        let today = store.sessionToday?.id
        List {
            Section {
                // MK24: Coach lives here now (the Routine took its tab).
                NavigationLink {
                    CoachView()
                } label: {
                    let count = store.coachProposals.count
                    LinkRow(icon: "sparkles", title: "Coach", detail: count == 0 ? "No changes suggested" : "\(count) suggested change\(count == 1 ? "" : "s")",
                            chevron: false)
                }
            }

            Section {
                ForEach(store.routines) { routine in
                    let canStart = !routine.exercises.isEmpty && store.activeWorkout == nil
                    HStack(spacing: 12) {
                        // MK23: starting was hidden behind a swipe.
                        Button {
                            Task { await store.startWorkout(routine) }
                        } label: {
                            Image(systemName: "play.circle.fill").font(.system(size: 34))
                        }
                        .buttonStyle(.borderless)
                        .tint(.green)
                        .disabled(!canStart)
                        .accessibilityLabel("Start \(routine.name)")
                        NavigationLink {
                            RoutineEditorView(routine: routine)
                        } label: {
                            VStack(alignment: .leading) {
                                HStack(spacing: 6) {
                                    Text(routine.name).font(.headline)
                                    // MK28: which day the split uses it on.
                                    ForEach(splitDays[routine.id] ?? [], id: \.self) { day in
                                        let isToday = routine.id == today && Calendar.current.isDateInToday(day)
                                        Text(isToday ? "Today" : day.formatted(.dateTime.weekday(.abbreviated)))
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .foregroundStyle(isToday ? Color.white : Color.secondary)
                                            .background(Capsule().fill(isToday ? Color.accentColor : Color.secondary.opacity(0.15)))
                                    }
                                }
                                Text(detail(routine))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    // MK22.1: start a workout from here too, not only from Today.
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        if canStart {
                            Button {
                                Task { await store.startWorkout(routine) }
                            } label: {
                                Label("Start", systemImage: "play.fill")
                            }
                            .tint(.green)
                        }
                    }
                    .contextMenu {
                        if canStart {
                            Button("Start workout", systemImage: "play.fill") { Task { await store.startWorkout(routine) } }
                        }
                        Button("Preview", systemImage: "list.bullet.clipboard") { previewing = routine }
                        Button("Duplicate", systemImage: "plus.square.on.square") { store.duplicateRoutine(routine) }
                    }
                }
                // MK22.1: a swipe used to delete the whole routine on the spot.
                .onDelete { offsets in
                    if let index = offsets.first { deleting = store.routines[index] }
                }
                .onMove(perform: store.moveRoutines)
            } header: {
                Text("Routines")
            } footer: {
                if !store.routines.isEmpty {
                    Text("Tap ▶ to start a routine, or its name to edit it.")
                }
            }

            CardioSection()

            Section {
                NavigationLink {
                    HistoryView()
                } label: {
                    LinkRow(icon: "clock.arrow.circlepath", title: "Workout history", detail: "\(store.workoutLogs.count) logged", chevron: false)
                }
            }
        }
        .navigationTitle("Workouts")
        .confirmationDialog("Delete this routine?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { routine in
            Button("Delete \(routine.name)", role: .destructive) {
                if let index = store.routines.firstIndex(where: { $0.id == routine.id }) {
                    store.deleteRoutines(at: IndexSet(integer: index))
                }
            }
            Button("Keep it", role: .cancel) {}
        } message: { _ in
            Text("Its exercises and their settings go with it. Workouts you've already logged stay in History.")
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { EditButton() }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showingNewRoutine = true } label: { Label("Empty routine", systemImage: "square.and.pencil") }
                    Button { building = true } label: { Label("Build one for me", systemImage: "hammer") }
                } label: { Image(systemName: "plus") }
                .accessibilityLabel("New routine")
            }
        }
        .navigationDestination(isPresented: $building) { RoutineBuilderView() }
        .navigationDestination(item: $previewing) { SessionPreviewView(routine: $0) }
        .alert("New routine", isPresented: $showingNewRoutine) {
            TextField("e.g. Back Day", text: $newRoutineName)
            Button("Create") {
                let name = newRoutineName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { store.addRoutine(named: name) }
                newRoutineName = ""
            }
            Button("Cancel", role: .cancel) { newRoutineName = "" }
        }
    }

    /// "6 exercises · last done 3 days ago".
    private func detail(_ routine: WorkoutRoutine) -> String {
        let count = routine.exercises.count
        let last = store.lastDone(routine)
        return "\(count) exercise\(count == 1 ? "" : "s") · "
            + (last > .distantPast ? "last done " + last.formatted(.relative(presentation: .named)) : "not done yet")
    }
}
