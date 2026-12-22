import SwiftUI

/// Monday–Sunday row on the Today screen (MK26). Trained days are a green circle with the session's short code
/// (CH, B, U, L, CA). MK28: the days ahead show what's planned (the split's sessions too) and its rest day is a moon,
/// not a miss.
struct GymWeekRow: View {
    @EnvironmentObject private var store: PhoneAppStore
    @State private var selectedDay: Date?

    private enum Mark {
        case trained(String), planned(String), rest, excused(String), missed, empty
    }

    private var calendar: Calendar { Calendar.current.mondayFirst }

    private var days: [Date] {
        let monday = calendar.monday(of: .now)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    private func logs(on day: Date) -> [WorkoutLog] {
        store.workoutLogs.filter { calendar.isDate($0.startedAt, inSameDayAs: day) }
            .sorted { $0.startedAt < $1.startedAt }
    }

    private func mark(_ day: Date) -> Mark {
        let dayLogs = logs(on: day)
        if !dayLogs.isEmpty { return .trained(Self.label(for: dayLogs)) }
        let past = day < calendar.startOfDay(for: .now)
        switch store.dayOn(day) {
        case .sick: return .excused("cross.case.fill")
        case .travel: return .excused("airplane")
        case .rest: return .rest
        case .open: return past ? .missed : .empty
        case .gym, .run, .basketball:
            guard !past else { return store.plannedTrainingDay(day) ? .missed : .empty }
            return .planned(store.plannedNames(on: day).map(Self.code(forName:)).joined(separator: "+"))
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(days, id: \.self) { day in
                    let isSelected = selectedDay == day
                    Button {
                        selectedDay = isSelected ? nil : day
                    } label: {
                        cell(day, mark(day), isSelected: isSelected)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(detailText(for: day))
                }
            }
            if let day = selectedDay {
                Text(detailText(for: day))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func cell(_ day: Date, _ mark: Mark, isSelected: Bool) -> some View {
        let isToday = calendar.isDateInToday(day)
        let fill: Color
        let text: String?
        let icon: String?
        switch mark {
        case .trained(let code): fill = .green; text = code; icon = nil
        case .planned(let code): fill = Color(.systemBackground); text = code; icon = nil
        case .rest: fill = .gray; text = nil; icon = "moon.zzz.fill"
        case .excused(let symbol): fill = .teal; text = nil; icon = symbol
        case .missed: fill = .red; text = nil; icon = "xmark"
        case .empty: fill = Color(.systemBackground); text = nil; icon = nil
        }
        var open = false
        switch mark {
        case .planned, .empty: open = true
        default: break
        }
        return VStack(spacing: 4) {
            Text(day.formatted(.dateTime.weekday(.narrow)))
                .font(.caption2.bold())
                .foregroundStyle(isToday ? Color.accentColor : Color.secondary)
            ZStack {
                Circle().fill(fill)
                Circle().stroke(isToday ? Color.accentColor : (open ? Color.gray.opacity(0.35) : Color.clear), lineWidth: isToday || isSelected ? 2 : 1)
                if let text {
                    Text(text)
                        .font(.system(size: text.count > 2 ? 10 : 13, weight: .heavy, design: .rounded))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .foregroundStyle(open ? Color.secondary : Color.white)
                        .padding(.horizontal, 2)
                }
                if let icon {
                    Image(systemName: icon).font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                }
            }
            .frame(width: 36, height: 36)
            Text("\(calendar.component(.day, from: day))")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private func detailText(for day: Date) -> String {
        let name = day.formatted(.dateTime.weekday(.wide))
        let dayLogs = logs(on: day)
        if !dayLogs.isEmpty { return name + ": " + dayLogs.map(\.routineName).joined(separator: ", ") }
        let past = day < calendar.startOfDay(for: .now)
        switch store.dayOn(day) {
        case .sick: return name + ": sick day (doesn't count against your week)"
        case .travel: return name + ": travel day (doesn't count against your week)"
        case .rest: return name + ": " + (store.goingOut(on: day).map { $0.skipped ? "night out, session skipped" : "night out, session moved" } ?? "rest day")
        case .open: return name + (past ? ": nothing logged" : ": nothing planned yet")
        case .gym, .run, .basketball: return name + (past ? ": didn't happen — " : ": ") + store.plannedNames(on: day).joined(separator: " + ")
        }
    }

    /// One code per day; a second session on the same day is joined with "+" (e.g. "CH+CA").
    static func label(for logs: [WorkoutLog]) -> String {
        var codes: [String] = []
        for log in logs {
            let code = code(for: log)
            if !codes.contains(code) { codes.append(code) }
        }
        if codes.count > 2 { return codes[0] + "+" }
        return codes.joined(separator: "+")
    }

    /// Code from a routine name alone (for planned days).
    static func code(forName routineName: String) -> String {
        let name = routineName.lowercased()
        if name.contains("basketball") { return "BB" }
        if name.contains("cardio") || name == "run" || name.hasSuffix(" run") { return "CA" }
        if name.contains("chest") { return "CH" }
        if name.contains("back") { return "B" }
        if name.contains("upper") { return "U" }
        if name.contains("leg") || name.contains("lower") { return "L" }
        let first = routineName.trimmingCharacters(in: .whitespaces).prefix(1).uppercased()
        return first.isEmpty ? "•" : first
    }

    static func code(for log: WorkoutLog) -> String {
        if log.source == ActivityKind.basketball.rawValue { return "BB" }
        if log.source == ActivityKind.run.rawValue { return "CA" }
        let name = log.routineName.lowercased()
        if name.contains("cardio") { return "CA" }
        if name.contains("chest") { return "CH" }
        if name.contains("back") { return "B" }
        if name.contains("upper") { return "U" }
        if name.contains("leg") || name.contains("lower") { return "L" }
        // Fall back to what was actually trained.
        let categories = log.exercises.map { $0.category ?? ExerciseCategory.guess(from: $0.exerciseName) }
        if !categories.isEmpty && categories.allSatisfy({ $0 == .cardio }) { return "CA" }
        let counts = Dictionary(grouping: categories.filter { $0 != .cardio && $0 != .other }, by: { $0 })
            .mapValues(\.count)
        switch counts.max(by: { $0.value < $1.value })?.key {
        case .chest?: return "CH"
        case .back?: return "B"
        case .legs?, .calves?: return "L"
        case .shoulders?, .biceps?, .triceps?: return "U"
        default:
            let first = log.routineName.trimmingCharacters(in: .whitespaces).prefix(1).uppercased()
            return first.isEmpty ? "✓" : first
        }
    }
}
