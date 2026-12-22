import SwiftUI

/// The week, day by day. MK28: it starts from what the split has (it used to look empty), and you change any day from
/// there: another workout, a run or basketball on top, rest, sick, travel or a night out.
struct WeekPlanView: View {
    @EnvironmentObject private var store: PhoneAppStore
    /// 0 = this week, 1 = next week.
    @State private var weekOffset: Int
    @State private var confirmClear = false
    @State private var showAutoPlan = false
    /// MK24.5: the night-out planner, on one night or (nil day) the list of nights.
    @State private var nightOut: NightOutSheet? = nil

    init(nextWeek: Bool = false) {
        _weekOffset = State(initialValue: nextWeek ? 1 : 0)
    }

    struct NightOutSheet: Identifiable {
        var day: Date?
        var id: String { day.map { "\($0.timeIntervalSince1970)" } ?? "list" }
    }

    private var calendar: Calendar { Calendar.current.mondayFirst }   // MK26: Monday, like the Today row

    private var days: [Date] {
        let monday = calendar.date(byAdding: .day, value: weekOffset * 7, to: calendar.monday(of: .now)) ?? .now
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    private var goalText: String {
        let excused = days.filter { store.extras.isExcused($0) }.count
        var text = "Weekly goal \(store.weeklyGoal)"
        if excused > 0 { text += " − \(excused) sick/travel = \(max(store.weeklyGoal - excused, 0))" }
        text += " gym sessions. "
        text += store.fixedSplitOn ? "The split sets the days; tap one to change it. Your changes are orange. " : "Tap a day to plan it. "
        return text + "A run or basketball goes on top of the session, and the gym gets easier before basketball."
    }

    var body: some View {
        List {
            Section {
                Picker("Week", selection: $weekOffset) {
                    Text("This week").tag(0)
                    Text("Next week").tag(1)
                }
                .pickerStyle(.segmented)
                ForEach(days, id: \.self) { day in
                    dayRow(day)
                }
            } footer: {
                Text(goalText)
            }

            Section {
                Button { nightOut = NightOutSheet(day: nil) } label: { Label("Going out…", systemImage: "party.popper") }
                NavigationLink {
                    GiveMeABreakView()
                } label: {
                    Label(store.activeBreak == nil ? "Give me a break" : "On a break: details", systemImage: "pause.circle")
                }
            } footer: {
                Text("Going out moves or skips the session you'd miss. A break is for busy stretches: assignments due, a work crunch, a move.")
            }

            BusyWeekSection(week: days.first ?? .now)

            Section {
                // The split has its own days, so there's nothing to fill or copy.
                if !store.fixedSplitOn {
                    Button { showAutoPlan = true } label: { Label("Auto-plan the open days", systemImage: "wand.and.stars") }
                    Button { store.copyPreviousWeek(into: days) } label: { Label("Copy the week before", systemImage: "doc.on.doc") }
                }
                Button(store.fixedSplitOn ? "Undo this week's changes" : "Clear this week's plan", role: .destructive) { confirmClear = true }
            }
        }
        .navigationTitle("Plan week")
        .sheet(isPresented: $showAutoPlan) {
            NavigationStack { AutoPlanSheet(days: days) }
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $nightOut) { sheet in
            NightOutPlanner(night: sheet.day).environmentObject(store)
        }
        .confirmationDialog(store.fixedSplitOn ? "Go back to the split for the rest of this week?" : "Clear the plan for this week?",
                            isPresented: $confirmClear, titleVisibility: .visible) {
            Button(store.fixedSplitOn ? "Undo my changes" : "Clear", role: .destructive) {
                if let first = days.first { store.clearWeekPlan(containing: first) }
            }
        }
    }

    private func dayRow(_ day: Date) -> some View {
        let done = store.workoutLogs.filter { calendar.isDate($0.startedAt, inSameDayAs: day) }
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(day.formatted(.dateTime.weekday(.wide)))
                    .font(.headline)
                    .foregroundStyle(calendar.isDateInToday(day) ? Color.accentColor : .primary)
                Text(day.formatted(.dateTime.day().month()))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if done.isEmpty {
                Menu { choices(day) } label: { planLabel(day) }
            } else {
                Label(done.map(\.routineName).joined(separator: ", "), systemImage: "checkmark.circle.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(.green)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func choices(_ day: Date) -> some View {
        let cardio = store.extras.cardioPlanned(on: day)
        if let move = store.goingOut(on: day) {
            Button { store.undoGoingOut(move) } label: { Label("Staying in: put the session back", systemImage: "arrow.uturn.backward") }
        } else if let moved = store.movedIn(on: day) {
            Button { store.undoGoingOut(moved) } label: { Label("Back to \(GoingOutText.weekday(moved.day))", systemImage: "arrow.uturn.backward") }
        } else if store.dayOn(day).isYourChoice {
            Button { store.setDay(day, to: .unplanned) } label: {
                Label(store.fixedSplitOn ? "Back to the split" : "Nothing planned", systemImage: "arrow.uturn.backward")
            }
        }
        Menu {
            ForEach(store.routines.filter { !$0.exercises.isEmpty }) { routine in
                Button(routine.name) { store.setDay(day, to: .routine(routine.id)) }
            }
        } label: { Label("Workout", systemImage: "dumbbell") }
        ForEach(ActivityKind.allCases) { kind in
            Button { store.setCardio(cardio == kind ? nil : kind, on: day) } label: {
                Label((cardio == kind ? "No " : "Add ") + (kind == .run ? "run" : "basketball"), systemImage: kind == .run ? "figure.run" : "basketball")
            }
        }
        Section {
            // The planner shows what's suggested (and the sets it takes off) before anything changes.
            if store.canGoOut(on: day) {
                Button { nightOut = NightOutSheet(day: day) } label: { Label("Going out this night…", systemImage: "party.popper") }
            }
            Button { store.setDay(day, to: .rest) } label: { Label("Rest day", systemImage: "moon.zzz") }
            Button { store.setDay(day, to: .ill) } label: { Label("Sick", systemImage: "cross.case") }
            Button { store.setDay(day, to: .travel) } label: { Label("Travel", systemImage: "airplane") }
        }
    }

    private func planLabel(_ day: Date) -> some View {
        let names = store.plannedNames(on: day).joined(separator: " + ")
        let missed = day < calendar.startOfDay(for: .now) && store.plannedTrainingDay(day)
        var look: (text: String, icon: String, color: Color)
        switch store.dayOn(day) {
        case .sick: look = ("Sick", "cross.case.fill", .red)
        case .travel: look = ("Travel", "airplane", .teal)
        case .rest where store.goingOut(on: day) != nil: look = ("Going out", "party.popper", .indigo)
        case .rest: look = ("Rest", "moon.zzz.fill", .secondary)
        case .open: look = ("Plan", "plus.circle", .secondary)
        case .run: look = (names, "figure.run", .orange)
        case .basketball: look = (names, "basketball", .orange)
        case .gym(_, _, let chosen):
            let changed = chosen || store.movedIn(on: day) != nil || store.extras.cardioPlanned(on: day) != nil
            look = (names, "dumbbell.fill", changed ? Color.orange : Color.primary)
        }
        if missed { look = ("Missed " + names, "xmark.circle.fill", .red) }
        return Label(look.text, systemImage: look.icon)
            .font(.subheadline.bold())
            .foregroundStyle(look.color)
            .lineLimit(1)
    }
}

/// Pick your training days; routines go on them in order, rest on the others.
struct AutoPlanSheet: View {
    @EnvironmentObject private var store: PhoneAppStore
    @Environment(\.dismiss) private var dismiss
    let days: [Date]
    @State private var weekdays: Set<Int> = []
    @State private var restOthers = true

    var body: some View {
        Form {
            Section {
                ForEach(days, id: \.self) { day in
                    let weekday = Calendar.current.component(.weekday, from: day)
                    Toggle(day.formatted(.dateTime.weekday(.wide)), isOn: Binding(
                        get: { weekdays.contains(weekday) },
                        set: { on in if on { weekdays.insert(weekday) } else { weekdays.remove(weekday) } }))
                }
            } header: {
                Text("Training days")
            } footer: {
                Text("\(weekdays.count) day\(weekdays.count == 1 ? "" : "s") · weekly goal \(store.weeklyGoal). Pre-selected from the days you usually train.")
            }
            Section {
                Toggle("Plan the other days as rest", isOn: $restOthers)
            } footer: {
                Text("Rest days planned ahead keep Sergeant Cluck calm on the day.")
            }
            Section {
                Button {
                    store.autoPlan(days: days, trainingWeekdays: weekdays, restOthers: restOthers)
                    dismiss()
                } label: {
                    Label("Fill the week", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(weekdays.isEmpty && !restOthers)
            }
        }
        .navigationTitle("Auto-plan")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if weekdays.isEmpty { weekdays = store.usualTrainingWeekdays() } }
    }
}
