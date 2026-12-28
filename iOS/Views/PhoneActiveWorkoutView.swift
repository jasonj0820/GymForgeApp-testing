import SwiftUI

/// Live workout on iPhone (opens full screen when a workout starts).
/// Every change is sent to the Watch, and Watch changes update this screen.
struct PhoneActiveWorkoutView: View {
    @EnvironmentObject private var store: PhoneAppStore
    @State private var weightText = ""
    @State private var repsText = ""
    @ObservedObject private var speeches = SpeechPlayer.shared
    @State private var minutesText = ""
    @State private var kmText = ""
    @State private var confirmDiscard = false
    @State private var editingNote = false
    @State private var noteDraft = ""
    /// The exercise the note being edited belongs to (it may stop being the current one meanwhile).
    @State private var noteExerciseID: UUID?
    /// Reps left in the tank for the set being entered (nil = not rated).
    @State private var effort: Int?
    @State private var warmupsDone: Set<String> = []
    @State private var flaggingPain: ExerciseDefinition?
    @State private var editingSet: SetEditTarget?
    @State private var managingExercise: ExerciseSlotTarget?
    /// Routine item id of the exercise getting a new swap option.
    @State private var addingSwapTo: UUID?
    @State private var swapNameDraft = ""
    @State private var addingExercise = false
    // MK24 (D)
    @StateObject private var listener = SetListener()
    @State private var spokenResult: String?
    @State private var spokenSetID: UUID?
    @State private var reordering = false
    @State private var nothingElse = false
    @State private var equivalentFor: ExerciseDefinition?   // MK25.3
    @State private var linkFor: ExerciseDefinition?   // MK29
    /// MK29: today's stuck lifts, worked out once when the screen opens.
    @State private var stuck: [PhaseCoach.Plateau] = []
    @State private var typingVariation = false
    @State private var variationDraft = ""
    @FocusState private var focusedField: Field?

    private enum Field { case weight, reps, minutes, km }

    private func number(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
    }
    private var typedWeight: Double? { number(weightText) }
    private var typedReps: Int? { Int(repsText.trimmingCharacters(in: .whitespaces)) }
    private var typedSeconds: Double? { number(minutesText).map { $0 * 60 } }
    private var typedKm: Double? { number(kmText) }

    var body: some View {
        // Split in two so the long modifier chain type-checks quickly.
        dialogs(screen)
    }

    private var screen: some View {
        Group {
            if let state = store.activeWorkout {
                workoutList(state)
            } else {
                ContentUnavailableView(
                    "No active workout",
                    systemImage: "figure.strengthtraining.traditional",
                    description: Text("Finished workouts are in Workouts → History.")
                )
            }
        }
        .navigationTitle(store.activeWorkout?.routine.name ?? "Workout")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top) {
            if let pr = store.prBanner {
                PRBanner(pr: pr)
                    .padding(.horizontal)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.4), value: store.prBanner)
        .overlay {
            if let tick = store.setTick {
                SetTickOverlay(tick: tick)
                    .id(tick.id)
            }
        }
        .overlay {
            if store.activeWorkout?.finishRequested == true {
                VStack(spacing: 12) {
                    SwiftUI.ProgressView()
                    Text("Saving on Apple Watch…").font(.headline)
                    Text("Heart rate and calories are being saved to Apple Health.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            }
        }
        .onChange(of: prefillKey) { _, _ in
            // New set: start with empty fields.
            weightText = ""
            repsText = ""
            minutesText = ""
            kmText = ""
            effort = nil
        }
        // MK23: the screen stays on while the workout screen is open (it used to dim and lock mid-rest).
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            Usage.opened("Workout screen")
            stuck = store.plateaus
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: weightText) { _, _ in sendDraft() }
        .onChange(of: repsText) { _, _ in sendDraft() }
        .onChange(of: minutesText) { _, _ in sendDraft() }
        .onChange(of: kmText) { _, _ in sendDraft() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    store.showWorkout = false
                } label: {
                    Image(systemName: "chevron.down")
                }
                .accessibilityLabel("Minimise")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    addingExercise = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add exercise")
            }
            if WorkoutStartAction.url != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { WorkoutStartAction.run() } label: { Image(systemName: "music.note") }
                        .accessibilityLabel("Start your music")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Finish") { store.finishWorkout() }
                    .bold()
                    .disabled(store.activeWorkout?.finishRequested == true)
            }
            ToolbarItemGroup(placement: .keyboard) {
                if focusedField == .weight {
                    Button("Next") { focusedField = .reps }
                } else if focusedField == .minutes {
                    Button("Next") { focusedField = .km }
                }
                Spacer()
                Button("Done") { focusedField = nil }
            }
        }
    }

    /// Sheets, alerts and dialogs for the workout screen.
    private func dialogs<Content: View>(_ content: Content) -> some View {
        content
        .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { store.cancelWorkout() }
        } message: {
            Text("Logged sets won't be saved and the Watch workout will end.")
        }
        .sheet(item: $flaggingPain) { exercise in
            PainFlagSheet(exercise: exercise) { flag in store.addPainFlag(flag) }
        }
        .sheet(item: $editingSet) { target in
            NavigationStack {
                EditSetView(target: target)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { editingSet = nil }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $addingExercise) {
            NavigationStack {
                ExercisePickerSheet(title: "Add exercise",
                                    suggestions: ExerciseLibrary.addSuggestions(for: store.activeWorkout?.routine, home: store.extras.trainingAtHome),
                                    showRoutineToggle: true) { name, alsoToRoutine in
                    if let exercise = store.makeExercise(named: name) {
                        store.addExerciseToWorkout(exercise, alsoToRoutine: alsoToRoutine)
                    }
                }
            }
        }
        .sheet(item: $managingExercise) { target in
            ExerciseSetsSheet(target: target)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $reordering) {
            ReorderRemainingSheet().environmentObject(store)
        }
        .sheet(item: $equivalentFor) { exercise in
            EquivalentWeightSheet(exercise: exercise) { weightText = "" }
                .environmentObject(store)
                .presentationDetents([.medium])
        }
        .sheet(item: $linkFor) { exercise in
            LiftLinkSheet(exercise: exercise).environmentObject(store).presentationDetents([.medium, .large])
        }
        // MK29: "usually 50, logged 100": asked before it counts for anything.
        .alert(store.outlierAsk?.title ?? "", isPresented: Binding(get: { store.outlierAsk != nil }, set: { if !$0 { store.outlierAsk = nil } }),
               presenting: store.outlierAsk) { question in
            Button("No, count it") { store.answerOutlier(question, outlier: false) }
            Button("Yes, leave it out of my progress") { store.answerOutlier(question, outlier: true) }
            Button("Fix the number", role: .cancel) { focusedField = .weight }
        } message: { question in
            Text(question.message)
        }
        .alert("Today's variation", isPresented: $typingVariation) {
            TextField("e.g. Wide grip", text: $variationDraft)
            Button("Save") {
                if let item = store.activeWorkout?.currentItem { store.setVariation(variationDraft, for: item) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only sessions with the same variation are compared.")
        }
        .alert("Nothing else to do first", isPresented: $nothingElse) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Every other exercise is done. Wait for the machine, or swap to another exercise.")
        }
        .alert("New swap option", isPresented: Binding(
            get: { addingSwapTo != nil },
            set: { if !$0 { addingSwapTo = nil } }
        )) {
            TextField("e.g. Machine Chest Press", text: $swapNameDraft)
                .textInputAutocapitalization(.words)
            Button("Add & swap now") { addSwapOption(swapNow: true) }
                .disabled(swapNameDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Just add") { addSwapOption(swapNow: false) }
                .disabled(swapNameDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saved to this exercise in your routine, so it's a swap option next time too (and on your Watch). It keeps its own history.")
        }
        .alert("Exercise note", isPresented: $editingNote) {
            TextField("e.g. Seat height 4", text: $noteDraft)
            Button("Save") {
                if let id = noteExerciseID ?? store.activeWorkout?.currentItem?.exercise.id {
                    store.updateNote(exerciseID: id, text: noteDraft)
                }
                noteExerciseID = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Shown on your iPhone and Watch whenever this exercise comes up.")
        }
    }

    private func addSwapOption(swapNow: Bool) {
        guard let id = addingSwapTo,
              let index = store.activeWorkout?.routine.exercises.firstIndex(where: { $0.id == id }) else { return }
        store.addSwapOption(named: swapNameDraft, at: index, swapNow: swapNow)
        addingSwapTo = nil
    }

    private var prefillKey: String {
        guard let state = store.activeWorkout, let item = state.currentItem else { return "none" }
        return "\(state.workoutID)-\(item.exercise.id)-\(state.sets(for: item).count)"
    }

    private func sendDraft() {
        if store.activeWorkout?.currentItem?.exercise.isCardio == true {
            store.sendDraft(weightKg: nil, reps: nil, durationSeconds: typedSeconds, distanceKm: typedKm)
        } else {
            store.sendDraft(weightKg: typedWeight, reps: typedReps)
        }
    }

    // MK20.8 layout: logging first. A one-line status row, then the current exercise with everything
    // needed to log a set on one screen; the Complete button and rest timer are pinned to the bottom so
    // they never scroll away. Coach, exercise list, context and help follow underneath.
    @ViewBuilder
    private func workoutList(_ state: ActiveWorkoutState) -> some View {
        List {
            // MK20.9: timer, Sergeant Cluck saying your quote, and the speeches — all at the top.
            Section {
                statusRow(state)
                motivationCard(state)
                // MK23: the player only takes a row once there's something to play (Settings → Sounds and reminders).
                if !speeches.tracks.isEmpty { SpeechMiniPlayer() }
                if state.deload {
                    Label("Light session — one less set, ~10% lighter. Won't affect progression.", systemImage: "leaf.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            if let item = state.currentItem, !state.isComplete {
                currentExercise(state, item)
            } else {
                Section {
                    Label("All planned sets done", systemImage: "checkmark.seal.fill")
                        .font(.headline)
                    Text("Tap Finish to save, or tap an exercise below to add an extra set.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                ForEach(Array(state.routine.exercises.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: 12) {
                        Button {
                            if index == state.exerciseIndex && !state.isFinished(item) {
                                // Already on it: show its sets instead (jumping would cancel the rest timer).
                                managingExercise = ExerciseSlotTarget(id: item.id)
                            } else if state.isFinished(item) && !state.isSkipped(item) {
                                store.addExtraSet(toExercise: index)
                            } else {
                                store.jumpToExercise(index)
                            }
                        } label: {
                            exerciseRow(state: state, index: index, item: item)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button {
                            managingExercise = ExerciseSlotTarget(id: item.id)
                        } label: {
                            Image(systemName: "pencil.circle")
                                .font(.title3)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Edit sets for \(item.exercise.name)")
                    }
                }
            } header: {
                HStack {
                    Text("Exercises")
                    Spacer()
                    if state.groups.filter({ group in !group.allSatisfy { state.isFinished(state.routine.exercises[$0]) } }).count > 1 {
                        Button("Reorder") { reordering = true }
                            .font(.caption.bold())
                            .textCase(nil)
                    }
                }
            }

            Section {
                SessionTagChips(selected: Set(state.sessionTags ?? []), compact: true) { store.toggleSessionTag($0) }
            } header: {
                Text("Today's context")
            }

            Section {
                // Finish is at the top right, and at the bottom once every set is done.
                Button("Discard workout", role: .destructive) { confirmDiscard = true }
            }

        }
        .listSectionSpacing(.compact)
        .safeAreaInset(edge: .bottom, spacing: 0) { actionBar(state) }
    }

    /// Elapsed time and sets done on one line.
    private func statusRow(_ state: ActiveWorkoutState) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 8) {
                Label(GFFormat.duration(context.date.timeIntervalSince(state.startedAt)), systemImage: "timer")
                Spacer()
                // MK24: when you'll be done at this pace.
                if let finish = store.estimatedFinish(state, now: context.date) {
                    Text("done ≈ \(finish.formatted(date: .omitted, time: .shortened))")
                        .foregroundStyle(.secondary)
                }
                Text("\(state.totalCompletedSets) / \(state.totalPlannedSets) sets")
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
    }

    /// Pinned to the bottom (and above the keyboard): the rest timer while resting, and the one button
    /// you press after every set — or Finish once everything's done.
    @ViewBuilder
    private func actionBar(_ state: ActiveWorkoutState) -> some View {
        VStack(spacing: 8) {
            if state.isResting, let end = state.restEndDate {
                restRow(state: state, end: end)
                    .font(.subheadline)
                // MK29: your coach between sets: how that one went, and what's next.
                if let said = CluckCoach.afterSet(state: state, logs: store.workoutLogs) {
                    Text(said)
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            spokenBanner
            if let item = state.currentItem, !state.isComplete {
                let exercise = item.exercise
                // MK23: with the boxes empty, Complete logs the planned (grey) numbers, and says which.
                let entry = setEntry(item)
                let usingPlan = !exercise.isCardio && (typedReps == nil || (typedWeight == nil && !exercise.isBodyweight))
                Button {
                    logSet(item)
                } label: {
                    VStack(spacing: 1) {
                        Label(exercise.isCardio ? "Log cardio" : "Complete set & rest", systemImage: exercise.isCardio ? "checkmark" : "timer")
                            .font(.headline)
                        if usingPlan, let entry {
                            Text("as planned: " + (exercise.isBodyweight ? "\(entry.reps) reps" : "\(GFFormat.kg(entry.weight)) kg × \(entry.reps)"))
                                .font(.caption)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(exercise.isCardio ? (typedSeconds ?? 0) <= 0 : entry == nil)
                .overlay(alignment: .leading) {
                    if !exercise.isCardio { micButton.padding(.leading, 6) }
                }
            } else {
                Button {
                    store.finishWorkout()
                } label: {
                    Label("Finish & save workout", systemImage: "flag.checkered")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(state.finishRequested == true)
            }
        }
        .padding(.horizontal)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.bar)
    }

    /// MK20.9: Sergeant Cluck saying your quote (from the coach style you picked). Changes after every set.
    private func motivationCard(_ state: ActiveWorkoutState) -> some View {
        let line = store.profile.coachStyle.workoutLine(workout: state.workoutID, step: state.totalCompletedSets)
        return HStack(spacing: 8) {
            CluckView(mood: .lockedIn, animated: true)
                .frame(width: 30, height: 30)
            Text(line)
                .font(.footnote.weight(.semibold))
                .italic()
                .fixedSize(horizontal: false, vertical: true)
                .id(line)
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.4), value: line)
        .accessibilityLabel("Sergeant Cluck: \(line)")
    }

    private func exerciseRow(state: ActiveWorkoutState, index: Int, item: RoutineExercise) -> some View {
        HStack {
            Image(systemName: state.isFinished(item) ? "checkmark.circle.fill" : (index == state.exerciseIndex ? "arrow.right.circle.fill" : "circle"))
                .foregroundStyle(state.isFinished(item) ? Color.green : Color.accentColor)
            if let label = state.supersetLabel(for: index) {
                Text(label)
                    .font(.caption.bold())
                    .foregroundStyle(.purple)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.exercise.name).foregroundStyle(.primary)
                if let original = state.swappedFrom(item) {
                    Text("swapped from \(original.name)").font(.caption2).foregroundStyle(.secondary)
                }
                if state.isSkipped(item) {
                    Text("skipped — tap to do it").font(.caption2).foregroundStyle(.orange)
                }
                let logged = state.sets(for: item)
                if !logged.isEmpty {
                    Text(logged.map(\.summaryText).joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            Text("\(state.sets(for: item).count) / \(item.exercise.defaultSets)")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func restRow(state: ActiveWorkoutState, end: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = end.timeIntervalSince(context.date)
            HStack {
                if remaining > 0 {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Rest \(GFFormat.duration(remaining.rounded(.up)))", systemImage: "hourglass")
                            .monospacedDigit()
                        if failedHeavySet(state) {
                            Text("Last set was to failure — take 30 s more")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                } else {
                    Label("Rest done — next set ready", systemImage: "bell.fill")
                }
                Spacer()
                Button("+30s") { store.addRest(seconds: 30) }
                Button("Skip") { store.skipRest() }
            }
            .buttonStyle(.quiet)
        }
    }

    /// The set just logged was to failure on a tiring lift: worth a little more rest.
    private func failedHeavySet(_ state: ActiveWorkoutState) -> Bool {
        guard let last = state.lastLoggedSet, last.rir == 0,
              let exerciseID = state.completedSets.first(where: { $0.value.contains { $0.id == last.id } })?.key,
              let exercise = state.exerciseDefinition(id: exerciseID),
              let info = ExerciseLibrary.profile(for: exercise.name) else { return false }
        return info.fatigue >= 2
    }

    @ViewBuilder
    private func currentExercise(_ state: ActiveWorkoutState, _ item: RoutineExercise) -> some View {
        let exercise = item.exercise
        let index = state.exerciseIndex
        let done = state.sets(for: item)
        let previous = store.previousLogToday(for: exercise)   // MK24.6: same grip as today
        let plan = store.setPlan(for: item)

        Section {
            exerciseHeader(state, item, done: done).fullSeparator()

            planRow(plan, exercise: exercise, done: done, index: index).fullSeparator()

            if exercise.isCardio {
                cardioFields(item)
            } else {
                if done.isEmpty {
                    warmupRow(state: state, item: item)
                }
                strengthFields(item).fullSeparator()
                sameWeightRow(state, item)   // MK24.6
                equivalentRow(state, item)   // MK25.3
                linkRow(state, item)   // MK29
                effortPicker
            }

            ForEach(done) { set in
                Button {
                    editingSet = SetEditTarget(id: set.id, exerciseID: exercise.id)
                } label: {
                    HStack {
                        Text(exercise.isCardio ? "Logged" : "Set \(set.setNumber)")
                            .foregroundStyle(.primary)
                        if set.isPR == true {
                            Image(systemName: "trophy.fill").foregroundStyle(.yellow)
                        }
                        Spacer()
                        if let recovery = set.heartRateRecovery {
                            Text("HR ↓\(Int(recovery))").font(.caption).foregroundStyle(.green)
                        }
                        Text(set.summary(load: exercise.load)).foregroundStyle(.secondary)
                        // MK10.1: against the same set last time.
                        if !exercise.isCardio, let index = done.firstIndex(where: { $0.id == set.id }),
                           let versus = SetComparison.arrow(set: set, index: index, previous: previous) {
                            Text("\(versus.text) \(versus.arrow.rawValue)")
                                .font(.caption2.bold().monospacedDigit())
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .foregroundStyle(versus.arrow == .up ? Color.green : (versus.arrow == .down ? Color.red : Color.secondary))
                        }
                        Image(systemName: "pencil")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .swipeActions {
                    Button(role: .destructive) {
                        store.deleteSet(id: set.id)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }

            if !exercise.isCardio, done.count >= 2,
               let advice = SetComparison.advice(current: done, previous: previous, repMin: exercise.repMin,
                                                 repMax: ProgressionEngine.topReps(for: exercise, at: done.map(\.weightKg).max() ?? 0),
                                                 assisted: exercise.isAssisted) {
                Label((done.count >= exercise.defaultSets ? "" : "So far: ") + advice, systemImage: "lightbulb")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Now")
        }
    }

    /// Name, set count and the per-exercise actions in one compact block.
    @ViewBuilder
    private func exerciseHeader(_ state: ActiveWorkoutState, _ item: RoutineExercise, done: [WorkoutSetLog]) -> some View {
        let exercise = item.exercise
        let index = state.exerciseIndex
        let options = state.swapOptions(for: item)
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(exercise.name).font(.title2.bold())
                    if let label = state.supersetLabel(for: index) {
                        Text("Superset \(label)")
                            .font(.caption.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.purple.opacity(0.15), in: Capsule())
                            .foregroundStyle(.purple)
                    }
                }
                Text(exercise.isCardio
                     ? "Target \(exercise.cardioMinutes) min"
                     : "Set \(min(done.count + 1, exercise.defaultSets)) of \(exercise.defaultSets) · \(exercise.repMin)–\(exercise.repMax) reps")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let machine = exercise.equipmentName {
                    Label(machine + (exercise.loadConvention == .total ? "" : " · " + exercise.loadConvention.title.lowercased()),
                          systemImage: "gearshape.2")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let original = state.swappedFrom(item) {
                HStack {
                    Text("Instead of \(original.name) — logged separately")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !store.isPermanent(item, in: state) {
                        Button("Make permanent") { store.makeSwapPermanent(at: index) }
                            .font(.caption.bold())
                            .buttonStyle(.borderless)
                    } else {
                        Label("Now in routine", systemImage: "checkmark").font(.caption).foregroundStyle(.green)
                    }
                }
            }

            // MK28: the two you use mid-set stay out; the rest are under More (it was six buttons in two rows).
            HStack(spacing: 8) {
                Menu {
                    ForEach(options) { option in
                        Button(option.name) { store.swapExercise(at: index, to: option) }
                    }
                    if !options.isEmpty { Divider() }
                    Button {
                        swapNameDraft = ""
                        addingSwapTo = item.id
                    } label: {
                        Label("Add swap option…", systemImage: "plus")
                    }
                } label: {
                    Label("Swap", systemImage: "arrow.triangle.2.circlepath").frame(maxWidth: .infinity)
                }
                Button {
                    store.skipExercise(at: index)
                } label: {
                    Label("Skip", systemImage: "forward.fill").frame(maxWidth: .infinity)
                }
                Menu {
                    // MK24: someone's on it. The next exercise comes up; this one waits until after.
                    Button {
                        if store.machineTaken() { Haptics.tap() } else { nothingElse = true }
                    } label: { Label("Machine in use: do the next one first", systemImage: "hourglass") }
                    if !exercise.isCardio {
                        VariationMenu(state: state, item: item) {
                            variationDraft = state.variations?[exercise.id] ?? ""
                            typingVariation = true
                        }
                        if !exercise.isBodyweight, !exercise.isAssisted {
                            Button { equivalentFor = exercise } label: { Label("Different machine: equivalent weight…", systemImage: "arrow.left.arrow.right") }
                        }
                    }
                    Button {
                        // MK29.2: the routine's own note, not today's "One set less today" with it.
                        noteDraft = (store.routines.flatMap(\.allExercises).first { $0.id == exercise.id } ?? exercise).notes ?? ""
                        noteExerciseID = exercise.id
                        editingNote = true
                    } label: { Label((exercise.notes ?? "").isEmpty ? "Add a note…" : "Edit the note…", systemImage: "note.text.badge.plus") }
                    Button { flaggingPain = exercise } label: { Label("Something hurts…", systemImage: "bandage") }
                } label: {
                    Label("More", systemImage: "ellipsis").frame(maxWidth: .infinity)
                }
            }
            .menuStyle(.button)
            .buttonStyle(.quiet)
            .font(.subheadline)
            .lineLimit(1)

            if let note = exercise.notes, !note.isEmpty {
                Label(note, systemImage: "note.text")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }

            if let plateau = stuck.first(where: { [exercise.historyKey, store.usualLift(exercise).historyKey].contains($0.id) }) {
                WorkoutPlateauBanner(plateau: plateau)
                    .id(exercise.historyKey)
            }

            let flags = store.extras.activePainFlags(for: exercise)
            if let flag = flags.last {
                VStack(alignment: .leading, spacing: 4) {
                    Label(flag.advice(swap: options.first?.name), systemImage: "bandage.fill")
                        .font(.footnote)
                        .foregroundStyle(flag.severity >= 3 ? Color.red : Color.orange)
                    Button("Feels fine now") { store.resolvePainFlags(for: exercise) }
                        .font(.caption.bold())
                        .buttonStyle(.borderless)
                }
            }
        }
    }

    /// Today's target for every set: ✓ done, the current one highlighted, plus any re-aim note.
    @ViewBuilder
    private func planRow(_ plan: SetPlan, exercise: ExerciseDefinition, done: [WorkoutSetLog], index exerciseIndex: Int) -> some View {
        if !exercise.isCardio {
            VStack(alignment: .leading, spacing: 6) {
                // MK20.8: "Sets today" lives here, beside the plan it changes.
                HStack(spacing: 8) {
                    Text("TODAY'S PLAN").font(.caption2.bold()).foregroundStyle(.secondary)
                    Spacer()
                    Stepper(value: Binding(get: { exercise.defaultSets }, set: { store.setPlannedSets($0, at: exerciseIndex) }),
                            in: max(1, done.count)...max(20, done.count)) {
                        Text("\(exercise.defaultSets) sets").font(.footnote.bold().monospacedDigit())
                    }
                    .fixedSize()
                }
                .padding(.bottom, 4)   // the stepper is taller than it says: it sat on a fourth set's chip
                if !plan.targets.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(0..<max(plan.targets.count, done.count), id: \.self) { index in
                                planChip(index: index, plan: plan, exercise: exercise, done: done)
                            }
                        }
                    }
                }
                if let effort = effortLine(plan) {
                    Label(effort, systemImage: "gauge.with.dots.needle.33percent")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                // While you rest, the bar at the bottom says it (MK29).
                if let note = plan.adjustment, store.activeWorkout?.isResting != true {
                    Label(note, systemImage: "arrow.triangle.branch")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                if let lighter = plan.suggestedWeightKg, done.count < exercise.defaultSets {
                    HStack {
                        Button("Use \(exercise.formatLoad(lighter))") {
                            weightText = GFFormat.kg(lighter)
                        }
                        .buttonStyle(.bordered)
                        .tint(.orange)
                        Button("Keep weight") {
                            if let last = done.last { weightText = GFFormat.kg(last.shownWeightKg) }
                        }
                        .buttonStyle(.bordered)
                    }
                    .font(.footnote)
                }
            }
        }
    }

    /// "Block week 2 of 4 · stop each set with ~2 reps left (last set ~1)".
    private func effortLine(_ plan: SetPlan) -> String? {
        guard let first = plan.targets.first?.rir else { return nil }
        let last = plan.targets.last?.rir ?? first
        var text = "Effort: " + EffortTarget.text(first)
        if last != first { text += " (last set " + EffortTarget.text(last) + ")" }
        if let label = store.activeWorkout?.blockLabel { text = label + " · " + text }
        return text
    }

    private func planChip(index: Int, plan: SetPlan, exercise: ExerciseDefinition, done: [WorkoutSetLog]) -> some View {
        let isDone = index < done.count
        let isCurrent = index == done.count
        let weight = isDone ? done[index].shownWeightKg : (plan.target(at: index)?.weightKg ?? 0)
        let reps = isDone ? done[index].reps : (plan.target(at: index)?.reps ?? 0)
        let weightText = weight > 0 ? GFFormat.kg(weight) : (exercise.isBodyweight ? "BW" : "?")
        return Text((isDone ? "✓ " : "\(index + 1) · ") + "\(weightText)×\(reps)")
            .font(.caption.monospacedDigit().weight(isCurrent ? .bold : .regular))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(isDone ? Color.green.opacity(0.18) : (isCurrent ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.12))))
    }

    /// Weight and reps side by side: big numbers, the grey ones are today's plan.
    @ViewBuilder
    private func strengthFields(_ item: RoutineExercise) -> some View {
        let hint = store.prefill(for: item)
        let exercise = item.exercise
        HStack(spacing: 10) {
            entryBox(exercise.isAssisted ? "Assistance" : (exercise.isBodyweight ? "Added weight" : (exercise.loadConvention == .stackLevel ? "Level" : "Weight")),
                     note: exercise.isAssisted ? "less = harder" : (exercise.isBodyweight ? "optional" : nil),
                     unit: exercise.isAssisted ? "kg" : exercise.loadConvention.unit, focus: .weight) {
                TextField(GFFormat.kg(hint.weightKg), text: $weightText)
                    .keyboardType(.decimalPad)
                    .focused($focusedField, equals: .weight)
            }
            entryBox("Reps", unit: "reps", focus: .reps) {
                TextField("\(hint.reps)", text: $repsText)
                    .keyboardType(.numberPad)
                    .focused($focusedField, equals: .reps)
            }
        }
    }

    /// MK24.6: a different grip keeps its own weight. "Same weight" aims at the usual way's weight for today
    /// (and back: "Own weight"). Shown once a variation is picked for this exercise.
    @ViewBuilder
    private func sameWeightRow(_ state: ActiveWorkoutState, _ item: RoutineExercise) -> some View {
        let exercise = item.exercise
        let usual = store.usualWeightKg(for: item)
        if let grip = state.variations?[exercise.id], !exercise.isBodyweight, usual > 0 {
            let on = state.sameWeight?.contains(exercise.id) == true
            let own = state.previousLog(for: exercise, logs: store.workoutLogs)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(on ? "\(grip) · same weight as usual" : "\(grip) · its own weight")
                        .font(.footnote.bold())
                    Text(on ? "Aiming at your usual \(exercise.formatLoad(usual))."
                            : (own.map { "Last time \(grip.lowercased()): \(exercise.formatLoad(exercise.isAssisted ? ($0.leastAssistanceKg ?? 0) : $0.bestWeightKg)). Usual: \(exercise.formatLoad(usual))." }
                               ?? "First time \(grip.lowercased()): pick a weight, or use your usual \(exercise.formatLoad(usual))."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button(on ? "Own weight" : "Same weight") {
                    weightText = ""   // the grey number follows the choice
                    store.setSameWeight(!on, for: item)
                    Haptics.tap()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(on ? Color.secondary : Color.accentColor)
            }
        }
    }

    /// MK25.3: home gym. A machine's weight mapped to your usual one ("39 kg usually = 32 kg here"),
    /// so targets show in this machine's kg and progress stays continuous. Set up under More → Different machine.
    @ViewBuilder
    private func equivalentRow(_ state: ActiveWorkoutState, _ item: RoutineExercise) -> some View {
        let exercise = item.exercise
        if !exercise.isBodyweight, !exercise.isAssisted, let saved = store.equivalent(for: exercise) {
            let on = state.equivalentRatio(for: exercise) != nil
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(on ? "Home machine: \(GFFormat.kg(saved.hereKg)) kg here = \(GFFormat.kg(saved.usualKg)) kg usual"
                            : "Usual weights (at the gym)")
                        .font(.footnote.bold())
                    Text(on ? "Type this machine's kg. Progress is tracked on your usual scale."
                            : "Home equivalent saved: \(GFFormat.kg(saved.hereKg)) kg = \(GFFormat.kg(saved.usualKg)) kg.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button(on ? "At gym" : "At home") {
                    weightText = ""   // the grey number follows
                    store.setTrainingAtHome(!on)
                    Haptics.tap()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(on ? Color.secondary : Color.accentColor)
                .accessibilityLabel(on ? "Training at the gym: use usual weights" : "Training at home: use equivalent weights")
                Button("Edit") { equivalentFor = exercise }
                    .buttonStyle(.borderless)
                    .font(.caption.bold())
            }
        }
    }

    /// MK29: a lift on other kit (Smith bench): what today's weight is worth on your usual one. The first time, the
    /// session itself sets the conversion.
    @ViewBuilder
    private func linkRow(_ state: ActiveWorkoutState, _ item: RoutineExercise) -> some View {
        let exercise = item.exercise
        if let link = state.links?[exercise.historyKey] {
            let weight = typedWeight ?? store.prefill(for: item).weightKg
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(GFFormat.kg(weight)) kg here = \(GFFormat.kg(ActiveWorkoutState.usualKg(weight, ratio: link.ratio))) kg on \(link.usualName)")
                        .font(.footnote.bold())
                    Text("Records and progress carry on from your \(link.usualName).").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button("Edit") { linkFor = exercise }
                    .buttonStyle(.borderless)
                    .font(.caption.bold())
            }
        } else if let usual = store.newKitFor(exercise) {
            Text("New kit for your \(usual). Today's weight sets the conversion, then records and progress carry on.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// One typed-in number in a box: small title, big number, unit. Tapping anywhere in the box starts typing.
    private func entryBox<Input: View>(_ title: String, note: String? = nil, unit: String, focus: Field,
                                       @ViewBuilder input: () -> Input) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(title).font(.caption.bold()).foregroundStyle(.secondary)
                if let note { Text(note).font(.caption2).foregroundStyle(.secondary) }   // MK24 (192): readable, not tertiary
            }
            .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                input()
                    .font(.title2.bold().monospacedDigit())
                Text(unit).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { focusedField = focus }
    }

    /// One warm-up at 40% of today's working weight before the first set.
    @ViewBuilder
    private func warmupRow(state: ActiveWorkoutState, item: RoutineExercise) -> some View {
        let key = "\(state.workoutID)-\(item.exercise.id)"
        let working = store.prefill(for: item).weightKg
        // From the exercise library: ramp-up sets for heavy compounds, none for isolation work.
        let ramps = CoachBrain.warmups(for: item.exercise, working: working)
        if !warmupsDone.contains(key), ramps?.isEmpty != true {
            let step = item.exercise.weightIncrementKg > 0 ? item.exercise.weightIncrementKg : 2.5
            let assisted = item.exercise.isAssisted
            // Assisted: warm up with MORE help (≈ +40%); otherwise 40% of the working weight.
            let warm = assisted ? max(((working * 1.4) / step).rounded(.up) * step, working + step) : (working * 0.4 / step).rounded() * step
            let detail = ramps.map { rampText($0, exercise: item.exercise) } ?? warmupText(assisted: assisted, warm: warm, working: working)
            HStack {
                Image(systemName: "flame").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Warm-up first").font(.subheadline.bold())
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { warmupsDone.insert(key) }
                    .buttonStyle(.bordered)
            }
        }
    }

    private func rampText(_ ramps: [SetTarget], exercise: ExerciseDefinition) -> String {
        if ramps.allSatisfy({ $0.weightKg <= 0 }) { return "Ramp up: an empty bar / light set × 10, then a couple of easy sets" }
        return "Ramp up: " + ramps.map { "\(exercise.formatLoad($0.weightKg)) × \($0.reps)" }.joined(separator: " · ")
    }

    private func warmupText(assisted: Bool, warm: Double, working: Double) -> String {
        if working <= 0 {
            return assisted ? "Easy set × 6 with plenty of assistance" : "Light weight × 10–12 (~40% of your working weight)"
        }
        if assisted {
            return "\(GFFormat.kg(warm)) kg assist × 6 (more help than your \(GFFormat.kg(working)) kg working sets)"
        }
        return "\(GFFormat.kg(warm)) kg × 10 (40% of \(GFFormat.kg(working)) kg)"
    }

    /// Reps left in the tank: guides the next set and the next session.
    private var effortPicker: some View {
        HStack(spacing: 6) {
            Text("Reps left")
            Spacer()
            ForEach([0, 1, 2, 3, 4], id: \.self) { value in
                Button {
                    effort = effort == value ? nil : value
                } label: {
                    Text(value == 0 ? "Fail" : (value == 4 ? "4+" : "\(value)"))
                        .font(.subheadline.bold())
                        .frame(minWidth: 30)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(effort == value ? Color.accentColor : Color.secondary.opacity(0.15)))
                        .foregroundStyle(effort == value ? Color.white : Color.primary)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    @ViewBuilder
    private func cardioFields(_ item: RoutineExercise) -> some View {
        let hint = store.cardioPrefill(for: item)
        HStack(spacing: 10) {
            entryBox("Time", unit: "min", focus: .minutes) {
                TextField(GFFormat.km(hint.minutes), text: $minutesText)
                    .keyboardType(.decimalPad)
                    .focused($focusedField, equals: .minutes)
            }
            entryBox("Distance", note: "optional", unit: "km", focus: .km) {
                TextField(hint.km.map { GFFormat.km($0) } ?? "–", text: $kmText)
                    .keyboardType(.decimalPad)
                    .focused($focusedField, equals: .km)
            }
        }
    }

    /// What Complete will log: what you typed, and for a box left empty, the planned number shown in grey.
    /// nil when there's nothing sensible to log (no plan and nothing typed).
    // MARK: MK24 — say the set

    private var micButton: some View {
        Button {
            Task {
                if listener.listening { await finishListening() } else { await listener.start { Task { await finishListening() } } }
            }
        } label: {
            Image(systemName: listener.listening ? "waveform" : "mic.fill")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(listener.listening ? Color.red : Color.white.opacity(0.22), in: Circle())
                .symbolEffect(.variableColor.iterative, isActive: listener.listening)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(listener.listening ? "Stop listening" : "Say the set, like 80 for 10")
    }

    @ViewBuilder
    private var spokenBanner: some View {
        if listener.listening {
            Label(listener.heard.isEmpty ? "Listening… say \"80 for 10\"" : "“\(listener.heard)”", systemImage: "mic.fill")
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if let problem = listener.problem {
            Label(problem, systemImage: "mic.slash").font(.footnote).foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if let result = spokenResult {
            HStack {
                Label(result, systemImage: spokenSetID == nil ? "questionmark.bubble" : "checkmark.bubble")
                    .font(.subheadline)
                Spacer()
                if let id = spokenSetID {
                    Button("Undo") {
                        store.deleteSet(id: id)
                        spokenSetID = nil
                        spokenResult = nil
                        Haptics.warning()
                    }
                    .font(.subheadline.bold())
                }
            }
        }
    }

    private func finishListening() async {
        let heard = await listener.stop()
        guard !heard.isEmpty else { return }
        if let logged = store.logSpoken(heard) {
            spokenSetID = store.activeWorkout?.lastLoggedSet?.id
            spokenResult = "Logged \(logged)"
            Haptics.success()
        } else if store.outlierAsk != nil {
            return   // MK29: it heard you, and is asking about the weight
        } else {
            spokenSetID = nil
            spokenResult = "Didn't catch a set in “\(heard)”. Try “80 for 10”."
        }
        let shown = spokenResult
        try? await Task.sleep(nanoseconds: 8_000_000_000)
        if spokenResult == shown { spokenResult = nil; spokenSetID = nil }
    }

    private func setEntry(_ item: RoutineExercise) -> (weight: Double, reps: Int)? {
        let hint = store.prefill(for: item)
        let reps = typedReps ?? hint.reps
        guard reps > 0 else { return nil }
        if item.exercise.isBodyweight { return (typedWeight ?? 0, reps) }
        let weight = typedWeight ?? hint.weightKg
        return weight > 0 ? (weight, reps) : nil
    }

    private func logSet(_ item: RoutineExercise) {
        focusedField = nil
        if item.exercise.isCardio {
            guard let seconds = typedSeconds, seconds > 0 else { return }
            store.completeSetOnPhone(weightKg: 0, reps: 0, durationSeconds: seconds, distanceKm: typedKm)
        } else if let entry = setEntry(item) {
            store.completeSetOnPhone(weightKg: entry.weight, reps: entry.reps, rir: effort)
        }
    }
}

struct PRBanner: View {
    let pr: PRHit

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "trophy.fill")
                .font(.title2)
                .foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text("New PR — \(pr.headline)").font(.headline)
                Text("\(pr.exerciseName): \(GFFormat.kg(pr.weightKg)) kg × \(pr.reps)").font(.subheadline)
                Text(pr.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.yellow.opacity(0.6), lineWidth: 1))
    }
}

/// MK24 (59): drag what's left into the order you want. Supersets move as one row; done exercises stay put.
struct ReorderRemainingSheet: View {
    @EnvironmentObject private var store: PhoneAppStore
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Row] = []

    struct Row: Identifiable, Equatable {
        let id: UUID          // first exercise of the group
        let title: String
        let detail: String
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title).font(.headline)
                            Text(row.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .onMove { rows.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("The top one comes up next. A half-done exercise stays where you are until it's finished.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("What's left")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        store.reorderRemaining(rows.map(\.id))
                        Haptics.success()
                        dismiss()
                    }
                }
            }
            .onAppear { rows = Self.rows(store.activeWorkout) }
        }
    }

    static func rows(_ state: ActiveWorkoutState?) -> [Row] {
        guard let state else { return [] }
        return state.groups.compactMap { group in
            let items = group.map { state.routine.exercises[$0] }
            guard let first = items.first, !items.allSatisfy({ state.isFinished($0) }) else { return nil }
            let left = items.reduce(0) { $0 + max(0, $1.exercise.defaultSets - state.sets(for: $1).count) }
            return Row(id: first.id, title: items.map(\.exercise.name).joined(separator: " + "),
                       detail: (items.count > 1 ? "Superset · " : "") + "\(left) set\(left == 1 ? "" : "s") left")
        }
    }
}

/// MK25.3: "I usually do 39 kg; on this machine it's 32 kg for the same reps."
struct EquivalentWeightSheet: View {
    @EnvironmentObject private var store: PhoneAppStore
    @Environment(\.dismiss) private var dismiss
    let exercise: ExerciseDefinition
    var onChange: () -> Void = {}
    @State private var usualText = ""
    @State private var hereText = ""

    private var usual: Double? { Double(usualText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) }
    private var here: Double? { Double(hereText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Usually") {
                        HStack(spacing: 4) {
                            TextField("39", text: $usualText).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            Text("kg").foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("On this machine") {
                        HStack(spacing: 4) {
                            TextField("32", text: $hereText).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            Text("kg").foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("The weight that feels the same for the same reps. While training at home, targets show in this machine's kg and your sets are saved on your usual scale, so charts and progression carry on.")
                }
                if store.equivalent(for: exercise) != nil {
                    Section {
                        Button("Remove equivalent", role: .destructive) {
                            store.removeEquivalent(for: exercise)
                            onChange()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(exercise.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let usual, let here {
                            store.saveEquivalent(usualKg: usual, hereKg: here, for: exercise)
                            onChange()
                        }
                        dismiss()
                    }
                    .disabled((usual ?? 0) <= 0 || (here ?? 0) <= 0)
                }
            }
            .onAppear {
                if let saved = store.equivalent(for: exercise) {
                    usualText = GFFormat.kg(saved.usualKg)
                    hereText = GFFormat.kg(saved.hereKg)
                } else if let last = store.previousLog(for: exercise)?.bestWeightKg, last > 0 {
                    usualText = GFFormat.kg(last)
                }
            }
        }
    }
}

/// MK29: which lift this one counts toward, and at what rate ("60 kg here = 50 kg on Bench Press").
struct LiftLinkSheet: View {
    @EnvironmentObject private var store: PhoneAppStore
    @Environment(\.dismiss) private var dismiss
    let exercise: ExerciseDefinition
    @State private var linked = true
    @State private var usualName = ""
    @State private var usualText = ""
    @State private var hereText = ""

    private func number(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
    }

    /// Lifts you've logged for the same muscles.
    private var choices: [String] {
        let names = store.progressExercises
            .filter { $0.category == exercise.category && $0.historyKey != exercise.historyKey && !$0.isAssisted && !$0.isCardio }
            .map(\.loggedName)
        return usualName.isEmpty || names.contains(usualName) ? names : [usualName] + names
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Counts toward another lift", isOn: $linked)
                    if linked {
                        Picker("Your usual lift", selection: $usualName) {
                            ForEach(choices, id: \.self) { Text($0).tag($0) }
                        }
                        field("On this kit", $hereText)
                        field("Is worth, usually", $usualText)
                    }
                } footer: {
                    Text("The two weights that feel the same for the same reps. Splitday works them out from your first session here; change them if they feel off. Records and the progress chart use your usual lift's kg. Your next targets stay in this kit's own kg.")
                }
                if store.extras.liftLinks[exercise.historyKey] != nil {
                    Section { Button("Work it out for me") { store.setLiftLink(nil, for: exercise); dismiss() } }
                }
            }
            .navigationTitle(exercise.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if !linked {
                            store.setLiftLink(LiftLinkChoice(link: nil), for: exercise)
                        } else if let here = number(hereText), let usual = number(usualText) {
                            store.setLiftLink(LiftLinkChoice(link: LiftLink(usualName: usualName, hereKg: here, usualKg: usual)), for: exercise)
                        }
                        dismiss()
                    }
                    .disabled(linked && (usualName.isEmpty || (number(hereText) ?? 0) <= 0 || (number(usualText) ?? 0) <= 0))
                }
            }
            .onAppear {
                if let link = store.liftLinks[exercise.historyKey] {
                    usualName = link.usualName
                    hereText = GFFormat.kg(link.hereKg)
                    usualText = GFFormat.kg((link.usualKg * 10).rounded() / 10)
                } else {
                    linked = store.extras.liftLinks[exercise.historyKey] == nil
                    usualName = store.newKitFor(exercise) ?? choices.first ?? ""
                    hereText = store.previousLog(for: exercise).map { GFFormat.kg($0.bestWeightKg) } ?? ""
                }
            }
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("kg", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                Text("kg").foregroundStyle(.secondary)
            }
        }
    }
}
