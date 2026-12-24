import SwiftUI

// MK11.1: session-context tags.

/// Tap-to-toggle chips for the four session-context tags.
struct SessionTagChips: View {
    let selected: Set<SessionTag>
    /// MK20.9: the live workout screen — two even columns, each tag on one line (2–3 short rows).
    var compact = false
    let toggle: (SessionTag) -> Void

    var body: some View {
        let columns = compact
            ? [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
            : [GridItem(.adaptive(minimum: 150), alignment: .leading)]
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(SessionTag.allCases) { tag in
                Button {
                    toggle(tag)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: selected.contains(tag) ? "checkmark.circle.fill" : tag.icon).frame(width: 22)
                        Text(tag.title)
                    }
                    .font(compact ? .footnote : .subheadline)
                    .lineLimit(compact ? 1 : nil)
                    .minimumScaleFactor(compact ? 0.8 : 1)
                    .foregroundStyle(selected.contains(tag) ? Color.orange : Color.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.quiet)
                .accessibilityAddTraits(selected.contains(tag) ? .isSelected : [])
            }
        }
    }
}

/// Session context on a saved workout (summary and history).
struct SessionTagSection: View {
    @EnvironmentObject private var store: PhoneAppStore
    let log: WorkoutLog

    var body: some View {
        Section {
            SessionTagChips(selected: log.tagSet) { store.toggleSessionTag($0, on: log) }
        } header: {
            Text("What kind of day was it?")
        } footer: {
            Text("Tag an unusual session so the coach doesn't read it as lost strength or a plateau. Easy-on-purpose and run-down sessions aren't used as \"last time\" for your next targets.")
        }
    }
}
