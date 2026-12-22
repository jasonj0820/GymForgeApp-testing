import Foundation

// More Training routine + progression checks (Foundation-only). Run: ./Scripts/run_mt_checks.sh
@main
struct MTChecks {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { fputs("FAIL: \(message)\n", stderr); exit(1) }
        print("ok  \(message)")
    }

    static func main() {
        let cal = Calendar.current
        let day: TimeInterval = 86_400
        let now = cal.startOfDay(for: .now).addingTimeInterval(19 * 3600)
        func at(_ daysAgo: Double, hour: Double = 18) -> Date { cal.startOfDay(for: now).addingTimeInterval(-daysAgo * day + hour * 3600) }
        func session(_ type: MTType, _ daysAgo: Double, minutes: Double, pressure: Double? = nil, tension: Double? = nil,
                     nir: Bool? = nil, expansion: Double? = nil, warnings: [MTWarning]? = nil) -> MTSession {
            var s = MTSession(type: type, start: at(daysAgo), end: at(daysAgo).addingTimeInterval(minutes * 60),
                              pressureInHg: pressure, tensionKg: tension, nir: nir, expansionPercent: expansion)
            s.warnings = warnings
            return s
        }

        // Routine (MK20.1): two options — NIR + PAC, or no NIR + static pump — taking turns
        check(MTPlan.options == [MTPlan.Day(nir: true, pumpType: .pac), MTPlan.Day(nir: false, pumpType: .pump)], "two options: NIR + PAC, no NIR + static pump")
        check(MTPlan.day([], now: now) == MTPlan.nirPAC, "first day: NIR + PAC")
        let yesterday = [session(.highTensionExtender, 1, minutes: 15, nir: true), session(.pac, 1, minutes: 25, pressure: 10)]
        let today = MTPlan.day(yesterday, now: now)
        check(today == MTPlan.pumpOnly, "NIR + PAC yesterday → no NIR + static pump today")
        check(today.extenderMinutes == 40 && today.pumpMinutes == 20, "static pump day is 40 min extending + 4 × 5 min pump")
        let dayAfter = MTPlan.day([session(.highTensionExtender, 3, minutes: 15, nir: true), session(.pump, 2, minutes: 20)], now: now)
        check(dayAfter == MTPlan.nirPAC && dayAfter.extenderMinutes == 50 && dayAfter.pumpMinutes == 25, "pump last time (missed a day) → NIR + PAC (50 + 25 min)")
        let started = MTPlan.day(yesterday + [session(.pump, 0, minutes: 5)], now: now)
        check(started == MTPlan.pumpOnly, "already pumped today → today stays static pump")
        let pickedAgain = MTPlan.day(yesterday + [session(.highTensionExtender, 0, minutes: 15, nir: true)], now: now)
        check(pickedAgain == MTPlan.nirPAC, "picked NIR + PAC again today → today shows NIR + PAC")
        let steps = MTPlan.steps(MTPlan.Day(nir: true, pumpType: .pac), pressure: 8.5, tension: 3)
        check(steps.count == 7 && steps[0].nir == true && steps[0].workMinutes == 15 && steps[1].nir == nil && steps[1].workMinutes == 35
              && steps[2...].allSatisfy { $0.type == .pac && $0.cue != nil }, "NIR PAC day timer: HTE 15 NIR → HTE 35 → 5 guided PAC steps")
        check(MTPlan.pacSteps.map(\.pressureInHg) == [7.5, 8, nil, 9, 10], "PAC vacuum −7.5 → −8 → released → −9 → −10")
        let run = MTActiveInterval.build(name: "Daily routine", steps: steps, now: now)
        let plainHTE = [MTPresetStep(type: .highTensionExtender, rounds: 1, workMinutes: 40, restMinutes: 0)]

        // How the timer saves each step: guided PAC folds into one session at its top vacuum.
        func runSteps(_ steps: [MTPresetStep]) -> MTData {
            var data = MTData()
            var run = MTActiveInterval.build(name: "test", steps: steps, now: now)
            var t = now
            for (phaseIndex, phase) in run.phases.enumerated() {
                run.index = phaseIndex
                if run.stepStarts[phase.stepIndex] == nil { run.stepStarts[phase.stepIndex] = t }
                if phase.kind == .work { run.workDone[phase.stepIndex, default: 0] += phase.seconds }
                t = t.addingTimeInterval(phase.seconds)
                let lastWork = !run.phases[(phaseIndex + 1)...].contains { $0.stepIndex == phase.stepIndex && $0.kind == .work }
                if phase.kind == .work, lastWork { _ = data.logStep(run, stepIndex: phase.stepIndex, end: t) }
            }
            return data
        }
        let guided = runSteps(MTPlan.pacSteps).sessions
        check(guided.count == 1 && guided[0].type == .pac && guided[0].pressureInHg == 10 && guided[0].duration == 25 * 60,
              "guided PAC saves as one 25-min PAC at −10 inHg, not five sessions")
        let routineDay = runSteps(steps).sessions
        check(routineDay.map(\.type) == [.highTensionExtender, .highTensionExtender, .pac] && routineDay[0].nir == true && routineDay[2].duration == 25 * 60,
              "NIR PAC day saves HTE+NIR, HTE, and one PAC")
        check(runSteps(MTPlan.steps(MTPlan.Day(nir: false, pumpType: .pump), pressure: 8.5, tension: 3)).sessions.map(\.rounds) == [1, 4],
              "static pump 4 × 5 stays one session of 4 rounds")
        check(run.phases.filter { $0.kind == .work }.reduce(0) { $0 + $1.seconds } == 75 * 60, "75 min of work on a NIR PAC day")
        check(MTPlan.pacSteps.map(\.workMinutes) == [2, 5, 3, 5, 10], "PAC: fill 2 → set 5 → fresh blood 3 → set 5 → final 10")
        check(MTPlan.pacSteps[4].cue?.contains("−10 inHg (−34 kPa)") == true && MTPlan.pacSteps[4].cue?.contains("+12 inHg (+41 kPa)") == true,
              "PAC cues show inHg and kPa for vacuum and clamp")
        var trainedToday = MTData(); trainedToday.sessions = [session(.pump, 0.4, minutes: 20)]
        let reminders = MTPlan.reminderDates(trainedToday, now: now)
        check(reminders.count == 6 && !reminders.contains { Calendar.current.isDate($0, inSameDayAs: now) },
              "8:45pm reminder skips today once trained, then the next 6 days")
        check(MTPlan.reminderDates(MTData(), now: at(0, hour: 21)).count == 6, "after 8:45pm, today's reminder is gone")
        var timing = MTData(); timing.activeInterval = MTActiveInterval.build(name: "HTE", steps: plainHTE, now: at(0, hour: 20.3))
        let duringTimer = MTPlan.reminderDates(timing, now: at(0, hour: 20.5))
        check(duringTimer.count == 6 && !duringTimer.contains { Calendar.current.isDate($0, inSameDayAs: now) },
              "no 'Time to train' at 8:45pm while a timer is running (steps save when they finish)")
        var hurt = MTData()
        hurt.sessions = [{ var s = MTSession(type: .pump, start: at(1, hour: 22), end: at(1, hour: 22.3)); s.warnings = [.pain]; return s }()]
        let restDates = MTPlan.reminderDates(hurt, now: now)
        let tomorrow = now.addingTimeInterval(day)
        check(restDates.count == 5 && !restDates.contains { cal.isDate($0, inSameDayAs: now) || cal.isDate($0, inSameDayAs: tomorrow) },
              "pain logged last night → no 'Time to train' for the 2 rest days the safety check asks for")
        check(run.phases.filter { $0.stepIndex >= 2 }.allSatisfy { $0.kind == .work }, "guided PAC runs straight through, no rests")
        let plain = MTPlan.steps(MTPlan.Day(nir: false, pumpType: .pump), pressure: nil, tension: nil)
        check(plain.count == 2 && plain[0].workMinutes == 40, "no-NIR timer: HTE 40 → static pump 4 × 5")
        let doneToday = [session(.highTensionExtender, 0, minutes: 15, nir: true), session(.highTensionExtender, 0, minutes: 35), session(.pac, 0, minutes: 25)]
        let nirDay = MTPlan.nirPAC
        check(MTPlan.isComplete(MTPlan.done(doneToday, day: nirDay, now: now), day: nirDay), "50 min (15 NIR) + 25 min PAC completes NIR + PAC")
        check(!MTPlan.isComplete(MTPlan.done(Array(doneToday.dropFirst()), day: nirDay, now: now), day: nirDay), "skipping the NIR part isn't complete")

        // MK22.1: "Continue" — the timer leaves out what's already done today
        func shape(_ steps: [MTPresetStep]) -> [String] {
            steps.map { "\($0.type.shortTitle)\($0.nir == true ? "+NIR" : "") \($0.rounds)x\(Int($0.workMinutes)) r\(Int($0.restMinutes))" }
        }
        func rest(_ day: MTPlan.Day, _ extender: Double, _ nir: Double, _ pump: Double) -> [String] {
            shape(MTPlan.remainingSteps(day, done: (extender, nir, pump), pressure: 8, tension: 3))
        }
        let pacShape = ["PAC 1x2 r0", "PAC 1x5 r0", "PAC 1x3 r0", "PAC 1x5 r0", "PAC 1x10 r0"]
        check(rest(nirDay, 0, 0, 0) == ["HTE+NIR 1x15 r0", "HTE 1x35 r2"] + pacShape && rest(nirDay, 0, 0, 0) == shape(steps),
              "nothing done → the whole NIR + PAC timer")
        check(rest(nirDay, 15, 15, 0) == ["HTE 1x35 r2"] + pacShape, "NIR part done → carries on with 35 min without NIR")
        check(rest(nirDay, 35, 15, 0) == ["HTE 1x15 r2"] + pacShape, "stopped 20 min into the second part → 15 min left, then PAC")
        check(rest(nirDay, 50, 15, 0) == pacShape, "extending done → straight to PAC")
        check(rest(nirDay, 50, 15, 7) == pacShape, "PAC stopped part-way → PAC from its first step again")
        check(rest(nirDay, 40, 0, 0) == ["HTE+NIR 1x15 r2"] + pacShape, "40 min without NIR already → only the NIR part is left before PAC")
        check(rest(nirDay, 50, 15, 25).isEmpty, "everything done → nothing left to time")
        let pumpDay = MTPlan.pumpOnly
        check(rest(pumpDay, 0, 0, 0) == ["HTE 1x40 r2", "Pump 4x5 r1"], "nothing done → HTE 40, then pump 4 × 5")
        check(rest(pumpDay, 40, 0, 10) == ["Pump 2x5 r1"], "2 pump rounds done → 2 left")
        check(rest(pumpDay, 25, 0, 20) == ["HTE 1x15 r0"], "pump done, extender short → the last 15 min, no switch rest")
        check(rest(pumpDay, 39.6, 0, 19.8).isEmpty, "under a minute short counts as done")

        func pacWeek(_ days: [Double]) -> Bool {
            var d = MTData(); d.sessions = days.map { session(.pac, $0, minutes: 29) }
            return MTSafety.advice(d, now: now).contains { $0.title == "Too much PAC this week" }
        }
        check(!pacWeek([0, 2, 4, 6]) && pacWeek([0, 1, 2, 3, 4]), "PAC 4×/week is fine, 5× in 7 days gets the 3–4×/week warning")

        // Progression
        func pumps(_ days: ClosedRange<Int>, pressure: Double, expansion: Double?) -> [MTSession] {
            days.map { session(.pump, Double($0), minutes: 20, pressure: pressure, expansion: expansion) }
        }
        func girth(_ sessions: [MTSession], _ measurements: [MTMeasurement] = []) -> MTProgression.Advice? {
            var data = MTData()
            data.sessions = sessions
            data.measurements = measurements
            return MTProgression.advice(for: .girth, data, now: now)
        }
        check(girth(pumps(1...30, pressure: 8.5, expansion: nil))?.kind == .needData, "no expansion logged → asks for before/after girth")
        check(girth(pumps(1...30, pressure: 7.5, expansion: 5))?.kind == .raise, "5% at the same pressure for weeks → raise one step")
        check(girth(pumps(1...30, pressure: 7.5, expansion: 5))?.message.contains("8.0–8.5") == true, "step is 0.5–1 inHg (7.5 → 8.0–8.5)")
        check(girth(pumps(1...30, pressure: 8.0, expansion: 5))?.message.contains("Go up to 8.5 inHg") == true, "never suggests past your 8.5 inHg max")
        let atMax = girth(pumps(1...30, pressure: 8.5, expansion: 5))
        check(atMax?.kind == .addTime && atMax?.message.contains("your max") == true && atMax?.message.contains("10 to 12 min") == true,
              "at 8.5 inHg (your max) → add time (PAC final set 10 → 12 min), not pressure")
        func pressureWarning(_ type: MTType, _ inHg: Double) -> Bool {
            var d = MTData(); d.sessions = [session(type, 1, minutes: 20, pressure: inHg)]
            return MTSafety.advice(d, now: now).contains { $0.title == "Pressure is high" }
        }
        check(!pressureWarning(.pump, 8.5) && !pressureWarning(.pac, 10) && pressureWarning(.pump, 9.5) && pressureWarning(.pac, 11),
              "'Pressure is high' only above your plan (pump 8.5, PAC −10 inHg)")
        check(girth(pumps(6...30, pressure: 8.0, expansion: 9) + pumps(1...5, pressure: 8.5, expansion: 5))?.kind == .hold,
              "changed pressure 5 days ago → hold it 2 weeks first")
        check(girth(pumps(1...30, pressure: 8.5, expansion: 14))?.kind == .tooMuch, "14% → don't chase pressure")
        check(girth(pumps(1...30, pressure: 8.5, expansion: 8) + [session(.pac, 2, minutes: 20, warnings: [.weakErections])])?.kind == .backOff,
              "weaker erections → back off, whatever the numbers")
        check(girth(pumps(1...20, pressure: 8.5, expansion: 8))?.kind == .keep, "good expansion, new routine → change nothing, judge in 2–3 months")
        let pac = (1...30).filter { $0 % 2 == 0 }.map { session(.pac, Double($0), minutes: 20, pressure: 6, expansion: 8) }
        let alt = (1...30).filter { $0 % 2 == 1 }.map { session(.pump, Double($0), minutes: 20, pressure: 8.5, expansion: 8) }
        check(girth(pac + alt)?.kind == .keep, "pump and PAC at their own pressures isn't read as 'changed every day'")
        // Guided PAC logged step by step (as MK18.2/MK19 did): −7.5 → −10 within each session isn't a daily "change".
        let splitPAC = (1...100).filter { $0 % 2 == 1 }.flatMap { daysAgo -> [MTSession] in
            var t = at(Double(daysAgo))
            return MTPlan.pacSteps.map { step in
                defer { t = t.addingTimeInterval(step.workMinutes * 60) }
                return MTSession(type: .pac, start: t, end: t.addingTimeInterval(step.workMinutes * 60), pressureInHg: step.pressureInHg, expansionPercent: 8)
            }
        }
        let pumpDays = (1...100).filter { $0 % 2 == 0 }.map { session(.pump, Double($0), minutes: 20, pressure: 8.5, expansion: 8) }
        check(MTProgression.lastSettingChange(splitPAC, track: .girth) == nil, "PAC's climbing vacuum isn't read as a settings change")
        let mixed = girth(splitPAC + pumpDays)
        check(mixed?.kind == .keep && mixed?.message.contains("changed settings") == false, "pump + guided PAC for 100 days → no false 'hold the new setting'")

        // Long term: the measurements decide. MK24.3: every one counts, including the morning after a session.
        let long = pumps(1...110, pressure: 8.5, expansion: 8)
        func measure(_ daysAgo: Double, mg: Double) -> MTMeasurement { MTMeasurement(date: at(daysAgo, hour: 8), mg: mg) }
        check(girth(long, [measure(100, mg: 12.0), measure(2, mg: 12.5)])?.message.contains("It's working") == true,
              "+0.5 cm, measured the morning after sessions → counts: it's working, change nothing")
        check(girth(long, [measure(100, mg: 12.0), measure(2, mg: 12.1)])?.kind == .addTime, "flat (within error) after 3+ months → add time, not pressure")
        check(MTProgression.measurements({ var d = MTData(); d.sessions = long; d.measurements = [measure(2, mg: 13), measure(50, mg: 12.8)]; return d }())
                .map(\.mg) == [12.8, 13], "every measurement counts, oldest first")
        // MK24.3: after-session expansion as a series.
        var expansionData = MTData()
        expansionData.sessions = pumps(1...3, pressure: 8.5, expansion: 9) + pumps(20...21, pressure: 8.5, expansion: 5)
            + [session(.highTensionExtender, 2, minutes: 30, tension: 2, expansion: 3.5), session(.pump, 4, minutes: 20, pressure: 8.5)]
        let girthSeries = MTProgression.expansionSeries(expansionData, track: .girth)
        check(girthSeries.count == 5 && girthSeries.first?.percent == 5 && girthSeries.last?.percent == 9,
              "girth expansion: Pump / PAC readings only, sessions without one skipped, oldest first")
        check(MTProgression.expansionSeries(expansionData, track: .length).map(\.percent) == [3.5], "length: the extender's stretch")
        check(MTProgression.averageExpansion(girthSeries, now: now) == 9, "2-week average leaves out older readings")
        // Already added time and pressure in the last 6 months and still flat → proper break
        let earlier = (125...175).filter { $0 % 2 == 0 }.map { session(.pump, Double($0), minutes: 10, pressure: 7.5, expansion: 8) }
        let stuck = earlier + long
        check(girth(stuck, [measure(100, mg: 12.0), measure(2, mg: 12.05)])?.kind == .takeBreak, "flat after adding time and intensity → take a proper break")
        // MK24 (173): your own wording replaces the built-in instruction; blank keeps the original.
        MTPlan.cueOverrides = ["pac.0": "My own first step", "pac.1": "   ", "pump": "Slow and steady"]
        check(MTPlan.pacSteps[0].cue == "My own first step" && MTPlan.pacSteps[1].cue == MTPlan.basePACSteps[1].cue, "PAC instruction overrides")
        check(MTPlan.steps(MTPlan.pumpOnly, pressure: 6, tension: 2).last?.cue == "Slow and steady", "static pump instruction override")
        check(MTPlan.builtInCues.count == MTPlan.basePACSteps.count + 3, "every built-in instruction is editable")
        MTPlan.cueOverrides = [:]
        check(MTPlan.pacSteps.map(\.cue) == MTPlan.basePACSteps.map(\.cue), "no overrides, original text")

        // MK24.1: pace toward a goal by a date.
        let paceNow = Date(timeIntervalSince1970: 1_800_000_000)
        let sixMonths = paceNow.addingTimeInterval(6 * MTPace.monthDays * 86_400)
        check(abs((MTPace.needed(current: 13.5, target: 14.478, now: paceNow, deadline: sixMonths) ?? 0) - 0.163) < 0.001,
              "≈0.98 cm in 6 months needs ≈0.16 cm a month")
        if case .onPace(let needed, let trend) = MTPace.status(current: 13.5, target: 14.478, trendPerMonth: 0.2, now: paceNow, deadline: sixMonths) {
            check(abs(needed - 0.163) < 0.001 && trend == 0.2, "trend above what's needed is on pace")
        } else {
            check(false, "a fast enough trend should be on pace")
        }
        if case .behind = MTPace.status(current: 13.5, target: 14.478, trendPerMonth: 0.05, now: paceNow, deadline: sixMonths) {} else {
            check(false, "a slow trend is behind")
        }
        check(MTPace.status(current: 14.5, target: 14.478, trendPerMonth: nil, now: paceNow, deadline: sixMonths) == .reached, "reached")
        check(MTPace.status(current: 13, target: 14, trendPerMonth: 0.3, now: sixMonths.addingTimeInterval(86_400), deadline: sixMonths) == .overdue,
              "past the date")
        let seeded = MTPlan.firstShortGoal(current: 13.6, girth: 11.5, now: paceNow)
        check(abs(seeded.lengthCM - 14.478) < 0.001 && abs(seeded.girthCM - 12.192) < 0.001 && seeded.length == .nbpl, "5.7 × 4.8 in, NBP")

        // MK26: estimated finish time.
        let finishSteps = [MTPresetStep(type: .highTensionExtender, rounds: 1, workMinutes: 40, restMinutes: 0),
                           MTPresetStep(type: .highTensionExtender, rounds: 4, workMinutes: 5, restMinutes: 1)]
        check(MTActiveInterval.totalSeconds(finishSteps) == (40 + 20 + 3) * 60, "40 min + 4 × 5 min with 3 rests between = 63 min")
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var finishing = MTActiveInterval.build(name: "Test", steps: finishSteps, now: t0)
        check(finishing.finishTime(at: t0.addingTimeInterval(600)) == t0.addingTimeInterval(63 * 60), "running: done 63 min after the start")
        finishing.pausedRemaining = 30 * 60   // paused with 30 min of the first step left
        check(finishing.finishTime(at: t0.addingTimeInterval(1200)) == t0.addingTimeInterval(1200 + (30 + 23) * 60),
              "paused: the rest of the program counted from now")
        // MK28.1: when the alarm rings.
        var running = MTData()
        running.activeInterval = MTActiveInterval.build(name: "Test", steps: finishSteps, now: t0)
        let ends = running.timerEnds(after: t0)
        check(ends.count == 8 && ends.first == t0.addingTimeInterval(40 * 60) && ends.last == t0.addingTimeInterval(63 * 60),
              "it rings after each of the 8 steps and rests, the last time when the program is over")
        running.activeInterval?.index = 1
        running.activeInterval?.phaseStartedAt = ends[0]
        check(running.timerEnds(after: ends[0]) == Array(ends.dropFirst()), "a step running out changes none of the later times")
        running.activeInterval?.pausedRemaining = 60
        check(running.timerEnds(after: ends[0]).isEmpty, "paused: nothing rings")
        var open = MTData()
        open.activeSession = MTActiveSession(type: .pump, start: t0)
        check(open.timerEnds(after: t0).isEmpty, "a stopwatch without a limit never rings")
        open.settings.limitMinutes[MTType.pump.rawValue] = 10
        check(open.timerEnds(after: t0) == [t0.addingTimeInterval(600)], "with one it rings at the limit")
        check(open.timerEnds(after: t0.addingTimeInterval(601)).isEmpty, "…once")
        var stamina = MTData()
        stamina.activeStamina = MTActiveStamina(start: t0, goalSeconds: 1200, accumulated: 300, runningSince: t0.addingTimeInterval(400))
        check(stamina.timerEnds(after: t0.addingTimeInterval(400)) == [t0.addingTimeInterval(1300)], "the goal counts what's already done")
        stamina.activeStamina?.runningSince = nil
        stamina.activeStamina?.cooldownUntil = t0.addingTimeInterval(700)
        check(stamina.timerEnds(after: t0.addingTimeInterval(640)) == [t0.addingTimeInterval(700)], "cooling down: it rings when that's over")
        // MK28.1: the saved file drops fractions of a second. The alarms mustn't move when it's read back.
        var before = MTData()
        before.activeInterval = MTActiveInterval.build(name: "Test", steps: finishSteps, now: t0.addingTimeInterval(0.7))
        before.activeStamina = MTActiveStamina(start: t0, goalSeconds: 1200, accumulated: 300.4, runningSince: t0.addingTimeInterval(400.9))
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        let after = try? decoder.decode(MTData.self, from: encoder.encode(before))
        check(after?.activeInterval?.phaseStartedAt == t0 && after?.timerEnds(after: t0) == before.timerEnds(after: t0),
              "locked and opened again: the same alarms")
        check(before.timerEnds(after: t0)[0] <= t0.addingTimeInterval(1300), "…never later than the timer itself")
        // MK28.1: which alarms change. `ends`: the 8 of the program above, at 40, 45, 46, 51, 52, 57, 58 and 63 minutes.
        func plan(_ wanted: [Date], _ set: [Date], after minutes: Double) -> (cancel: [Date], add: [Date]) {
            MTAlarms.plan(wanted: wanted, set: set, now: t0.addingTimeInterval(minutes * 60))
        }
        func same(_ a: (cancel: [Date], add: [Date]), _ cancel: [Date], _ add: [Date]) -> Bool { a.cancel == cancel && a.add == add }
        check(same(plan(ends, [], after: 0), [], ends), "started: all set ahead")
        check(same(plan(Array(ends.dropFirst()), ends, after: 40.1), [], []), "a step ran out: its alarm keeps ringing, the rest stay")
        check(same(plan(Array(ends.dropFirst(2)), ends, after: 45.1), [ends[0]], []), "one nobody stopped makes way for the next")
        check(same(plan([], ends, after: 40.1), ends, []), "paused or stopped: all gone, the ringing one too")
        let later = ends.map { $0.addingTimeInterval(60) }
        check(same(plan(later, ends, after: 10), ends, later), "a minute more: all moved")
        check(same(plan([], [ends[7]], after: 63.1), [], []), "the program is over: the last one keeps ringing")
        check(same(plan(later, [ends[7]], after: 64), [ends[7]], later), "a new timer silences the last one's alarm")
        let many = (1...14).map { t0.addingTimeInterval(Double($0) * 60) }
        check(same(plan(many, [], after: 0), [], Array(many.prefix(10))), "ten at a time")
        check(same(plan(Array(many.dropFirst()), Array(many.prefix(10)), after: 1.1), [], [many[10]]), "…and one more each time one goes off")
        print("PASS: More Training checks")
    }
}
