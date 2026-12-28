import SwiftUI

struct RootTabView: View {
    @EnvironmentObject private var store: PhoneAppStore
    @EnvironmentObject private var dayfold: DayfoldStore
    @State private var tab: String
    @State private var showWhatsNew = false

    /// MK23: which tab opens first (demo screens ask for a specific one).
    init(startTab: String = "today") {
        _tab = State(initialValue: startTab)
    }

    var body: some View {
        tabs
            // MK23: once per new build.
            .sheet(isPresented: $showWhatsNew) {
                NavigationStack { WhatsNewView(asSheet: true) }
            }
            .onChange(of: tab) { _, new in Usage.opened("Tab: " + new.capitalized) }
            // MK10: runs / basketball recorded on the iPhone.
            .modifier(PhoneRecorderPresenter(recorder: store.phoneRecorder))
            // MK29.2: the coach's brief first, then the workout, in the same place.
            .fullScreenCover(isPresented: Binding(
                get: { store.startBrief != nil || (store.showWorkout && store.activeWorkout != nil) },
                set: {
                    store.showWorkout = $0
                    if !$0 { store.startBrief = nil }
                }
            )) {
                NavigationStack {
                    if let brief = store.startBrief { StartBriefView(brief: brief) } else { PhoneActiveWorkoutView() }
                }
                .environmentObject(store)
            }
            .sheet(item: $store.summaryLog) { log in
                NavigationStack { WorkoutSummaryView(log: log) }
                    .environmentObject(store)
            }
            .sheet(item: $store.cardioSummary) { session in
                NavigationStack {
                    Group {
                        if session.kind == .run {
                            RunDetailView(session: session)
                        } else {
                            BasketballDetailView(session: session)
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { store.cardioSummary = nil }
                        }
                    }
                }
                .environmentObject(store)
            }
            .sheet(isPresented: $store.showWeeklyReview) {
                NavigationStack {
                    WeeklyReviewView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { store.showWeeklyReview = false }
                            }
                        }
                }
                .environmentObject(store)
            }
            // Tapping the Sunday-night notification opens the review (also on a cold launch).
            .onReceive(NotificationCenter.default.publisher(for: .openWeeklyReview)) { _ in
                PhoneAppDelegate.pendingReview = false
                store.showWeeklyReview = true
            }
            // MK24: a routine reminder (or the Routine quick action) switches to the Routine tab.
            .onReceive(NotificationCenter.default.publisher(for: .dayfoldOpenRoutine)) { _ in
                tab = "routine"
            }
            .alert("Something needs attention", isPresented: Binding(
                get: { dayfold.errorMessage != nil },
                set: { if !$0 { dayfold.errorMessage = nil } }
            )) {
                Button("OK") { dayfold.errorMessage = nil }
            } message: {
                Text(dayfold.errorMessage ?? "")
            }
            .onAppear {
                Usage.opened("Tab: " + tab.capitalized)
                if WhatsNewView.isDue {
                    // A brand-new install has nothing "new" to be told about.
                    if store.workoutLogs.isEmpty { WhatsNewView.markSeen() } else { showWhatsNew = true }
                }
                if PhoneAppDelegate.pendingReview {
                    PhoneAppDelegate.pendingReview = false
                    store.showWeeklyReview = true
                }
            }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            NavigationStack { TodayView() }
                .tabItem { Label("Today", systemImage: "bolt.heart") }
                .tag("today")
            NavigationStack { RoutinesView() }
                .tabItem { Label("Workouts", systemImage: "list.bullet.rectangle") }
                .tag("workouts")
            // MK24: the routine gets its own tab; Coach moved to the top of Workouts.
            NavigationStack { RoutineScreen() }
                .tabItem { Label("Routine", systemImage: "checklist") }
                .tag("routine")
            NavigationStack { ExerciseProgressView() }
                .tabItem { Label("Progress", systemImage: "chart.xyaxis.line") }
                .tag("progress")
            NavigationStack { BodyView() }
                .tabItem { Label("Body", systemImage: "figure") }
                .tag("body")
        }
    }
}

/// Shared card styling.
/// MK24 (192): a solid, adaptive card with a hairline edge. The old thin material nearly vanished on a white
/// background in light mode and flattened in dark mode; this keeps the card clearly apart in both, and
/// secondary text on it stays above 4.5:1.
struct CardBackground: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.secondarySystemBackground)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.12 : 0.07), lineWidth: 0.75))
            .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.04), radius: 6, y: 2)
    }
}

/// Just the card's surface (no padding), for views that already lay out their own padding.
struct CardSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.secondarySystemBackground)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.12 : 0.07), lineWidth: 0.75))
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }
    /// MK24 (192, 198): the card surface for views that pad themselves (More Training's cards too).
    func cardSurface() -> some View { modifier(CardSurface()) }
    /// MK28: a card holding a stack of `LinkRow`s.
    func linkCard() -> some View {
        buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
    }
    /// A List row whose line starts at its left edge (iOS starts it at the row's first label).
    func fullSeparator() -> some View { alignmentGuide(.listRowSeparatorLeading) { $0[.leading] } }
}

/// MK28: the buttons that aren't a card's main one: light grey, dark text, all one height.
struct QuietButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 12)
            .frame(minHeight: controlSize == .small ? 28 : 34)
            .background(Color.primary.opacity(configuration.isPressed ? 0.16 : 0.08), in: Capsule())
            .contentShape(Capsule())
            .foregroundStyle(Color.primary.opacity(isEnabled ? 1 : 0.35))
    }
}

extension ButtonStyle where Self == QuietButtonStyle {
    static var quiet: QuietButtonStyle { QuietButtonStyle() }
}

/// MK28: the one "icon, title, detail" row for links (there were four copies of it).
struct LinkRow: View {
    let icon: String
    let title: String
    var detail: String? = nil
    var tint: Color = .accentColor
    /// Off inside a List or Form, which draws its own.
    var chevron = true

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            if chevron { Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary) }
        }
        .padding(.vertical, chevron ? 9 : 2)
        .contentShape(Rectangle())
    }
}

struct InsightRow: View {
    let insight: CoachInsight

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: insight.systemImage)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(insight.title).font(.headline)
                Text(insight.message).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}
