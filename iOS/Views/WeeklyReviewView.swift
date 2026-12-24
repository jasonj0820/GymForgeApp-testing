import SwiftUI

/// Sunday-night review: sessions vs goal, plan vs done, sets per muscle (direct + half for secondary
/// work), your priority muscles, and follow-up on coaching you accepted.
struct WeeklyReviewView: View {
    @EnvironmentObject private var store: PhoneAppStore
    /// 0 = the week being reviewed (this week on Sunday, otherwise last week); −1 = the one before.
    @State private var offset = 0

    var body: some View {
        let start = store.reviewWeekStart(offset: offset)
        let review = store.weeklyReview(weekStart: start)
        List {
            Section {
                HStack {
                    Button { offset -= 1 } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(.borderless)
                    Spacer()
                    Text(weekTitle(review)).font(.headline)
                    Spacer()
                    Button { offset += 1 } label: { Image(systemName: "chevron.right") }
                        .buttonStyle(.borderless)
                        .disabled(offset >= 0)
                }
                .fullSeparator()
                LabeledContent("Sessions", value: "\(review.sessions) / \(review.goal)")
                if review.excusedDays > 0 {
                    LabeledContent("Sick / travel days", value: "\(review.excusedDays) (goal lowered)")
                }
                if review.planned > 0 {
                    LabeledContent("Planned workouts done", value: "\(review.plannedDone) / \(review.planned)")
                }
                LabeledContent("PRs", value: "\(review.prs)")
                // MK24 (152): the week as a picture.
                let card = WeeklyRecapCard(title: weekTitle(review), sessions: review.sessions, goal: review.goal, prs: review.prs,
                                           volumeKg: store.workoutLogs.filter { $0.countsAsTraining && $0.startedAt >= start && $0.startedAt < start.addingTimeInterval(7 * 86_400) }
                                               .reduce(0) { $0 + $1.totalVolumeKg },
                                           streak: store.consistency.streakWeeks, verdict: verdict(review))
                ShareLink(item: card.image, preview: SharePreview("My week in training", image: card.image)) {
                    Label("Share the week as a picture", systemImage: "square.and.arrow.up")
                }
            } footer: {
                if offset != 0 { Text(verdict(review)) }   // the newest week has the coach's check-in
            }

            // MK29: the week in a few words and one thing for the next one.
            if offset == 0 {
                let call = store.coachCall
                Section {
                    Text(store.checkIn(review)).font(.subheadline)
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Next: \(call.title)", systemImage: call.icon).font(.subheadline.bold())
                        Text(call.message).font(.caption).foregroundStyle(.secondary)
                        if let proposal = call.proposal { ProposalButtons(proposal: proposal) }
                    }
                } header: {
                    Text("Coach's check-in")
                }
            }

            SkipVerdictSection(weekStart: start)   // MK26

            Section {
                ForEach(review.muscles) { muscle in
                    muscleRow(muscle, isPriority: review.priorities.contains(muscle.id))
                }
            } header: {
                Text("Sets per muscle")
            } footer: {
                Text("Direct sets count fully; secondary work (e.g. triceps on bench press) counts as half a set. Targets: 10–20 for big muscles, 6–14 for arms. Tap the star to make a muscle a priority.")
            }

            if !review.priorities.isEmpty {
                Section("Priorities") {
                    ForEach(review.priorities, id: \.self) { muscle in
                        if let week = review.muscles.first(where: { $0.id == muscle }) {
                            let enough = week.effective >= (week.low + week.high) / 2
                            Label(enough
                                  ? "\(muscle.title): \(format(week.effective)) sets — getting the extra work."
                                  : "\(muscle.title): \(format(week.effective)) sets — a priority needs about \(format((week.low + week.high) / 2))+.",
                                  systemImage: enough ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(enough ? Color.green : Color.orange)
                                .font(.subheadline)
                        }
                    }
                }
            }

            Section {
                if review.followUps.isEmpty {
                    Text("Nothing accepted yet. Accept a change from your coach and it's followed up here.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(review.followUps) { follow in
                    VStack(alignment: .leading, spacing: 4) {
                        if let name = follow.suggestion.exerciseName {
                            Text(name).font(.caption.bold()).foregroundStyle(.secondary)
                        }
                        Text(follow.suggestion.text).font(.subheadline)
                        Label(follow.status, systemImage: follow.done ? "checkmark.circle.fill" : "clock")
                            .font(.caption)
                            .foregroundStyle(follow.done ? Color.green : Color.orange)
                    }
                    .swipeActions {
                        Button("Done with it") { store.resolveSuggestion(follow.suggestion.id) }
                            .tint(.green)
                    }
                }
            } header: {
                Text("Coaching you accepted")
            } footer: {
                if !review.followUps.isEmpty { Text("Swipe left when you're done with one.") }
            }

            // MK24 (123): how the routine went.
            Section {
                RoutineStatsBlock(start: start, end: start.addingTimeInterval(7 * 86_400), title: "Routine")
            }
            Section {
                NavigationLink {
                    WeekPlanView(nextWeek: Calendar.current.component(.weekday, from: .now) == 1)   // MK26: Sunday plans the coming week
                } label: {
                    Label("Plan your week", systemImage: "calendar.badge.plus")
                }
            } footer: {
                Text("Plan rest days ahead and Sergeant Cluck stays calm on them.")
            }
        }
        .navigationTitle("Weekly review")
        .onAppear { UserDefaults.standard.set(Date(), forKey: SundayResetView.reviewOpenedKey) }   // MK24: Sunday reset ticks it
        .navigationBarTitleDisplayMode(.inline)
    }

    private func muscleRow(_ muscle: MuscleWeek, isPriority: Bool) -> some View {
        let color: Color = muscle.effective < muscle.low ? .orange : (muscle.effective > muscle.high ? .purple : .green)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Button {
                    store.togglePriorityMuscle(muscle.id)
                } label: {
                    Image(systemName: isPriority ? "star.fill" : "star")
                        .foregroundStyle(isPriority ? Color.yellow : Color.secondary)
                }
                .buttonStyle(.borderless)
                Text(muscle.id.title).font(.subheadline.bold())
                Spacer()
                Text("\(format(muscle.direct)) direct" + (muscle.secondary > 0 ? " + \(format(muscle.secondary / 2)) secondary" : ""))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(muscle.status)
                    .font(.caption.bold())
                    .foregroundStyle(color)
            }
            SwiftUI.ProgressView(value: min(muscle.effective, muscle.high), total: muscle.high)
                .tint(color)
        }
    }

    private func format(_ value: Double) -> String {
        value.rounded() == value ? "\(Int(value))" : String(format: "%.1f", value)
    }

    private func weekTitle(_ review: PhoneAppStore.WeeklyReview) -> String {
        let end = Calendar.current.date(byAdding: .day, value: -1, to: review.weekEnd) ?? review.weekEnd
        return review.weekStart.formatted(.dateTime.day().month()) + " – " + end.formatted(.dateTime.day().month())
    }

    private func verdict(_ review: PhoneAppStore.WeeklyReview) -> String {
        let low = review.muscles.filter { $0.effective < $0.low && $0.id != .calves && $0.id != .core }.map(\.id.title)
        var parts: [String] = []
        if review.goal > 0 {
            parts.append(review.sessions >= review.goal ? "Goal hit." : "\(review.goal - review.sessions) session\(review.goal - review.sessions == 1 ? "" : "s") short of the goal.")
        }
        if !low.isEmpty { parts.append("Under target: " + low.joined(separator: ", ") + ".") }
        if review.prs > 0 { parts.append("\(review.prs) PR\(review.prs == 1 ? "" : "s") — nice.") }
        return parts.joined(separator: " ")
    }
}

/// MK24 (152): the weekly recap, drawn for sharing.
struct WeeklyRecapCard: View {
    let title: String
    let sessions: Int
    let goal: Int
    let prs: Int
    let volumeKg: Double
    let streak: Int
    let verdict: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased()).font(.caption.bold()).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(sessions)").font(.system(size: 56, weight: .bold, design: .rounded))
                Text("/ \(goal) sessions").font(.title3).foregroundStyle(.secondary)
            }
            HStack(spacing: 18) {
                stat("\(prs)", "records", "trophy.fill")
                stat(String(format: "%.1f t", volumeKg / 1000), "lifted", "scalemass.fill")
                if streak > 0 { stat("\(streak)", "week streak", "flame.fill") }
            }
            Text(verdict).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
            Text("Splitday").font(.caption.bold()).foregroundStyle(.orange)
        }
        .padding(22)
        .frame(width: 360, alignment: .leading)
        .background(Color(.systemBackground))
    }

    private func stat(_ value: String, _ label: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(value, systemImage: icon).font(.headline).foregroundStyle(.orange)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    @MainActor
    var image: Image {
        let renderer = ImageRenderer(content: self)
        renderer.scale = 3
        return renderer.uiImage.map { Image(uiImage: $0) } ?? Image(systemName: "photo")
    }
}

/// MK26: the week's skipped sessions with their reasons, and Sergeant Cluck's call on each: a good reason, or you
/// lacking. Apple Intelligence judges when the iPhone has it, Splitday's rules otherwise. Judged again only when
/// the skips or reasons change (a reason added after the verdict gets a new one).
struct SkipVerdictSection: View {
    @EnvironmentObject private var store: PhoneAppStore
    let weekStart: Date
    @State private var verdict: SkipVerdict?
    @State private var judging = false
    @State private var asking: SkipItem?

    var body: some View {
        let items = store.skipItems(weekOf: weekStart)
        let key = SkipJudge.key(items)
        if !items.isEmpty {
            Section {
                if let verdict, verdict.key == key {
                    HStack(alignment: .top, spacing: 12) {
                        CluckView(mood: verdict.lacking == 0 ? .proud : verdict.lacking == verdict.calls.count ? .furious : .annoyed, animated: false)
                            .frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verdict.headline).font(.headline)
                            Text(verdict.summary).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else if judging {
                    ProgressView("Sergeant Cluck is judging…")
                }
                ForEach(items) { item in
                    let call = verdict?.key == key ? verdict?.calls.first(where: { Calendar.current.isDate($0.day, inSameDayAs: item.day) }) : nil
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("\(item.day.formatted(.dateTime.weekday(.wide))) · \(item.session)").font(.subheadline.weight(.semibold))
                            Spacer()
                            if let call {
                                Label(call.fair ? "Fair" : "Lacking", systemImage: call.fair ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .font(.caption.bold())
                                    .foregroundStyle(call.fair ? Color.green : Color.red)
                            }
                        }
                        Text(item.reason.map { "\"\($0)\"" } ?? "No reason given").font(.caption).foregroundStyle(.secondary)
                        if let call { Text(call.why).font(.caption) }
                        if item.reason == nil {
                            Button("Say why") { asking = item }.font(.caption.bold()).buttonStyle(.borderless)
                        }
                    }
                }
            } header: {
                Text("Skipped sessions")
            } footer: {
                if verdict?.key == key, verdict?.byAppleIntelligence == true {
                    Text("Judged by Apple Intelligence, on this iPhone.")
                } else {
                    Text("Judged by Splitday's rules. \(AskCoach.unavailableReason ?? "")")
                }
            }
            .task(id: key) {
                verdict = store.skipVerdict(weekOf: weekStart)
                guard verdict?.key != key else { return }
                judging = true
                verdict = await store.judgeSkips(weekOf: weekStart)
                judging = false
            }
            .sheet(item: $asking) { item in
                SkipReasonSheet(question: "Why did you miss \(item.day.formatted(.dateTime.weekday(.wide)))'s \(item.session.lowercased())?") {
                    store.recordSkipReason($0, on: item.day, session: item.session)
                }
            }
        }
    }
}
