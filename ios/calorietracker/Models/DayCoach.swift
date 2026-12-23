import Foundation

/// What a workout counts as when it is compared with the weekly plan.
nonisolated enum DayCoachActivity: String, Codable, Hashable, CaseIterable, Sendable {
    case strength, run, badminton, walk, other

    /// Reads a plan word ("weights", "easy 5 km run") or an Apple Health title ("Functional Strength").
    init(_ text: String) {
        let t = text.lowercased()
        func has(_ words: String...) -> Bool { words.contains { t.contains($0) } }
        if has("strength", "weight", "gym", "lift", "core", "cross training") { self = .strength }
        else if has("run", "jog") { self = .run }
        else if has("badminton") { self = .badminton }
        else if has("walk") { self = .walk }
        else { self = .other }
    }
}

/// The user's normal week. Keys are Calendar weekdays (1 = Sunday); an empty day is a rest day.
nonisolated struct DayCoachWeek: Codable, Equatable, Sendable {
    static let storageKey = "dayCoach.week.v1"

    var days: [Int: String] = [:]

    var isEmpty: Bool { days.values.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

    func items(on weekday: Int) -> [String] {
        (days[weekday] ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.lowercased() != "rest" }
    }

    static func load(from defaults: UserDefaults = .standard) -> DayCoachWeek {
        guard let data = defaults.data(forKey: storageKey),
              let week = try? JSONDecoder().decode(DayCoachWeek.self, from: data) else { return DayCoachWeek() }
        return week
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

nonisolated struct DayCoachWorkout: Codable, Equatable, Sendable {
    var title: String
    var start: Date
    var minutes: Int
    var calories: Int?

    var activity: DayCoachActivity { DayCoachActivity(title) }
}

/// The latest facts from Apple Health and the diary.
nonisolated struct DayCoachSnapshot: Codable, Equatable, Sendable {
    static let storageKey = "dayCoach.snapshot.v1"

    /// Finished workouts from the last eight days.
    var workouts: [DayCoachWorkout] = []
    /// Hours asleep, and the day the user woke up.
    var sleepHours: Double?
    var sleepDay: Date?
    var activeCalories: Int?
    var activeDay: Date?
    /// Food in the diary, and the day it belongs to.
    var eaten = 0
    var protein = 0
    var foodDay: Date?
    var calorieGoal = 0
    var proteinGoal = 0

    static func load(from defaults: UserDefaults = .standard) -> DayCoachSnapshot {
        guard let data = defaults.data(forKey: storageKey),
              let snapshot = try? JSONDecoder().decode(DayCoachSnapshot.self, from: data) else { return DayCoachSnapshot() }
        return snapshot
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }

    func workouts(on day: Date, calendar: Calendar) -> [DayCoachWorkout] {
        workouts.filter { calendar.isDate($0.start, inSameDayAs: day) }.sorted { $0.start < $1.start }
    }

    func sleep(for day: Date, calendar: Calendar) -> Double? {
        guard let sleepDay, calendar.isDate(sleepDay, inSameDayAs: day) else { return nil }
        return sleepHours
    }
}

nonisolated struct DayCoachMessage: Equatable, Sendable {
    var title: String
    var body: String
}

/// Decides what to tell the user, from facts only. No AI and no network, so it
/// works in the background and always says the same thing for the same day.
nonisolated enum DayCoach {
    /// Training days in a row after which the next day is a rest day.
    static let maximumStreak = 6
    static let shortSleepHours = 6.0
    static let veryShortSleepHours = 4.5

    /// `now` is when the message is written: a later day's "yesterday" has not happened yet.
    static func morning(day: Date, now: Date, week: DayCoachWeek, snapshot: DayCoachSnapshot, unit: EnergyUnit = .current, calendar: Calendar = .current) -> DayCoachMessage {
        let plan = week.items(on: calendar.component(.weekday, from: day))
        let sleep = snapshot.sleep(for: day, calendar: calendar)
        let food = snapshot.calorieGoal > 0
            ? " " + String(localized: "Food today: \(energy(snapshot.calorieGoal, unit)), \(snapshot.proteinGoal) g protein.", table: "DayCoach") : ""

        if let sleep, sleep < veryShortSleepHours {
            return DayCoachMessage(title: String(localized: "Take it easy today", table: "DayCoach"),
                                   body: String(localized: "You slept only \(hours(sleep)). Skip hard training and take a walk.", table: "DayCoach") + food)
        }
        let streak = trainingStreak(before: day, snapshot: snapshot, calendar: calendar)
        if streak >= maximumStreak {
            return DayCoachMessage(title: String(localized: "Rest day", table: "DayCoach"),
                                   body: String(localized: "You trained \(streak) days in a row. Take today off or go for a walk.", table: "DayCoach") + food)
        }
        if plan.isEmpty {
            return DayCoachMessage(title: String(localized: "Rest day", table: "DayCoach"),
                                   body: String(localized: "Nothing is planned today. A walk is enough.", table: "DayCoach") + food)
        }
        var body = ""
        if let sleep, sleep < shortSleepHours {
            body = String(localized: "You slept \(hours(sleep)), so keep it light.", table: "DayCoach")
        } else if calendar.isDate(day, inSameDayAs: now),
                  missedStrength(before: day, week: week, snapshot: snapshot, calendar: calendar),
                  !plan.contains(where: { DayCoachActivity($0) == .strength }) {
            body = String(localized: "You missed weights yesterday. Add them today if you feel fresh.", table: "DayCoach")
        } else if let sleep {
            body = String(localized: "You slept \(hours(sleep)). Good to go.", table: "DayCoach")
        }
        return DayCoachMessage(title: String(localized: "Today: \(plan.joined(separator: " + "))", table: "DayCoach"),
                               body: (body + food).trimmingCharacters(in: .whitespaces))
    }

    static func evening(day: Date, week: DayCoachWeek, snapshot: DayCoachSnapshot, unit: EnergyUnit = .current, calendar: Calendar = .current) -> DayCoachMessage {
        let plan = week.items(on: calendar.component(.weekday, from: day))
        let done = snapshot.workouts(on: day, calendar: calendar)
        let doneKinds = Set(done.map(\.activity))
        // An activity we cannot name is met by any workout.
        let pending = plan.filter { item in
            let kind = DayCoachActivity(item)
            return kind == .other ? done.isEmpty : !doneKinds.contains(kind)
        }

        let title: String
        if plan.isEmpty { title = done.isEmpty ? String(localized: "Good rest day", table: "DayCoach") : String(localized: "Done: \(names(done))", table: "DayCoach") }
        else if pending.isEmpty { title = String(localized: "Training done", table: "DayCoach") }
        else { title = String(localized: "Still pending: \(pending.joined(separator: ", "))", table: "DayCoach") }

        var parts: [String] = []
        if plan.isEmpty == false, pending.isEmpty { parts.append(names(done) + ".") }
        let hasFood = snapshot.foodDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false
        if !hasFood || snapshot.eaten == 0 {
            parts.append(String(localized: "No food logged today. Tell me what you ate.", table: "DayCoach"))
        } else if snapshot.calorieGoal > 0 {
            let left = snapshot.calorieGoal - snapshot.eaten
            let proteinLeft = snapshot.proteinGoal - snapshot.protein
            if left < -100 { parts.append(String(localized: "You are \(energy(-left, unit)) over. Take a walk and eat normally tomorrow.", table: "DayCoach")) }
            else if left < 0 { parts.append(String(localized: "Food is right on target.", table: "DayCoach")) }
            else { parts.append(String(localized: "\(energy(left, unit)) left.", table: "DayCoach")) }
            if proteinLeft > 15 { parts.append(String(localized: "You still need \(proteinLeft) g protein.", table: "DayCoach")) }
        }
        return DayCoachMessage(title: title, body: parts.joined(separator: " "))
    }

    /// Facts for the AI coach and the voice assistant (English, like the rest of their prompt), so neither asks for what the watch already knows.
    static func contextLines(now: Date, week: DayCoachWeek, snapshot: DayCoachSnapshot, calendar: Calendar = .current) -> [String] {
        var facts: [String] = []
        if !week.isEmpty {
            let plan = week.items(on: calendar.component(.weekday, from: now))
            facts.append("- Planned today: \(plan.isEmpty ? "rest" : plan.joined(separator: ", "))")
        }
        if let sleep = snapshot.sleep(for: now, calendar: calendar) { facts.append(String(format: "- Slept last night: %.1f h", sleep)) }
        if let active = snapshot.activeCalories, let day = snapshot.activeDay, calendar.isDate(day, inSameDayAs: now) {
            facts.append("- Active energy so far today: \(active) kcal")
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE yyyy-MM-dd"
        let recent = snapshot.workouts.sorted { $0.start > $1.start }.prefix(20)
        for workout in recent {
            let energy = workout.calories.map { ", \($0) kcal" } ?? ""
            facts.append("- \(formatter.string(from: workout.start)): \(workout.title), \(workout.minutes) min\(energy)")
        }
        guard !facts.isEmpty else { return [] }
        return ["", "## Apple Watch and weekly plan",
                "These come from Apple Health. Treat them as completed training and never ask the user to log them again. Watch calories are estimates: do not raise the food target because of them."] + facts
    }

    static func trainingStreak(before day: Date, snapshot: DayCoachSnapshot, calendar: Calendar) -> Int {
        var count = 0
        while count < 8,
              let previous = calendar.date(byAdding: .day, value: -(count + 1), to: day),
              snapshot.workouts(on: previous, calendar: calendar).contains(where: { $0.activity != .walk }) {
            count += 1
        }
        return count
    }

    private static func missedStrength(before day: Date, week: DayCoachWeek, snapshot: DayCoachSnapshot, calendar: Calendar) -> Bool {
        // With no workouts at all, Health access is probably off: say nothing rather than blame the user.
        guard !snapshot.workouts.isEmpty, let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return false }
        let planned = week.items(on: calendar.component(.weekday, from: yesterday)).contains { DayCoachActivity($0) == .strength }
        return planned && !snapshot.workouts(on: yesterday, calendar: calendar).contains { $0.activity == .strength }
    }

    private static func names(_ workouts: [DayCoachWorkout]) -> String {
        workouts.map { String(localized: "\($0.title) \($0.minutes) min", table: "DayCoach") }.joined(separator: ", ")
    }

    static func hours(_ value: Double) -> String {
        let minutes = Int((value * 60).rounded())
        return String(localized: "\(minutes / 60) h \(minutes % 60) min", table: "DayCoach")
    }

    private static func energy(_ kcal: Int, _ unit: EnergyUnit) -> String {
        "\(unit.displayValue(kcal: kcal)) \(unit.symbol)"
    }

    /// Hours covered by the asleep intervals, counting time that two devices both recorded only once.
    static func mergedHours(_ intervals: [DateInterval]) -> Double {
        var total: TimeInterval = 0
        var end: Date?
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            let start = max(interval.start, end ?? interval.start)
            if interval.end > start { total += interval.end.timeIntervalSince(start) }
            end = max(end ?? interval.end, interval.end)
        }
        return total / 3600
    }
}
