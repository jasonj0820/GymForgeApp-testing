import SwiftUI

struct CoachView: View {
    @EnvironmentObject private var store: PhoneAppStore

    var body: some View {
        let call = store.coachCall
        let others = store.coachProposals.filter { $0.id != call.proposal?.id }
        List {
            // MK29: one message at a time: what matters most now, and the change that goes with it.
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label(call.title, systemImage: call.icon).font(.headline)
                    Text(call.message).font(.subheadline)
                    if let proposal = call.proposal { ProposalButtons(proposal: proposal) }
                }
                .padding(.vertical, 4)
                NavigationLink { WeekChangesView() } label: { Label("What each lift does next, and why", systemImage: "arrow.up.arrow.down") }
                NavigationLink { AskCoachView() } label: { Label("Ask the coach", systemImage: "bubble.left.and.text.bubble.right") }
            } header: {
                Text("Your coach · \(store.profile.coachStyle.title)")
            }
            Section {
                FocusPicker()
                if !others.isEmpty {
                    NavigationLink("\(others.count) more idea\(others.count == 1 ? "" : "s") for later") { CoachSuggestionsView() }
                }
            } header: {
                Text("Training focus")
            } footer: {
                Text("Nothing changes until you accept. Two changes a week at most, so you can tell what worked.")
            }

            Section {
                ForEach(store.coachInsights) { insight in
                    VStack(alignment: .leading, spacing: 8) {
                        InsightRow(insight: insight)
                        if let action = insight.action, let title = insight.actionTitle {
                            Button(title) { store.perform(action) }
                                .buttonStyle(.bordered)
                                .padding(.leading, 40)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Where you stand")
            } footer: {
                Text("Goal: \(store.profile.goal.title). Change it, or the coach's style, in Settings → Training and coach.")
            }

            TrainingBlockSection()
            LiftGoalsSection()

            Section {
                NavigationLink { MuscleVolumeView() } label: { Label("Muscles & routine check", systemImage: "figure.arms.open") }
                NavigationLink { AccessoryRotationView() } label: {
                    let ready = store.accessoryRotationPlan.count
                    LabeledContent { Text(store.rotationDue ? "\(ready) ready" : "") } label: {
                        Label("Rotate accessories", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
            }
        }
        .navigationTitle("Coach")
    }
}
