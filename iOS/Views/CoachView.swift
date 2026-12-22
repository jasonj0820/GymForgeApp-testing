import SwiftUI

struct CoachView: View {
    @EnvironmentObject private var store: PhoneAppStore

    var body: some View {
        let proposals = store.coachProposals
        List {
            // MK24: plain-English questions, and why this week looks the way it does.
            Section {
                NavigationLink { AskCoachView() } label: { Label("Ask the coach", systemImage: "bubble.left.and.text.bubble.right") }
                NavigationLink { WeekChangesView() } label: { Label("This week's changes and why", systemImage: "arrow.up.arrow.down") }
            }
            Section {
                FocusPicker()
                ForEach(proposals.prefix(3)) { ProposalRow(proposal: $0) }
                if proposals.isEmpty {
                    Label("No changes suggested — your plan looks good.", systemImage: "checkmark.seal")
                        .foregroundStyle(.green)
                }
                if proposals.count > 3 {
                    NavigationLink("All \(proposals.count) suggestions") { CoachSuggestionsView() }
                }
            } header: {
                Text("Suggested changes")
            } footer: {
                Text("Nothing changes until you accept.")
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
                Text("Insights")
            } footer: {
                Text("Goal: \(store.profile.goal.title) · Style: \(store.profile.coachStyle.title). Change these in Settings → Training and coach.")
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
