import Foundation
import Testing
@testable import calorietracker

struct DayCoachTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int = 7) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    /// 23 December 2026 is a Wednesday.
    private let week = DayCoachWeek(days: [
        2: "Badminton, Weights", 3: "Easy 5 km run", 4: "Badminton, Weights", 5: "Badminton",
        6: "Badminton, Weights", 7: "Long run", 1: "",
    ])

    private func workout(_ title: String, _ day: Int, minutes: Int = 60) -> DayCoachWorkout {
        DayCoachWorkout(title: title, start: date(day, 8), minutes: minutes, calories: 400)
    }

    private func snapshot(_ workouts: [DayCoachWorkout] = [], sleep: Double? = nil, on day: Int = 23, eaten: Int = 0, protein: Int = 0) -> DayCoachSnapshot {
        var value = DayCoachSnapshot()
        value.workouts = workouts
        value.sleepHours = sleep
        value.sleepDay = date(day)
        value.eaten = eaten
        value.protein = protein
        value.foodDay = date(day)
        value.calorieGoal = 2_300
        value.proteinGoal = 150
        return value
    }

    private func morning(_ day: Int, _ snapshot: DayCoachSnapshot, writtenOn now: Int? = nil) -> DayCoachMessage {
        DayCoach.morning(day: date(day), now: date(now ?? day, 6), week: week, snapshot: snapshot, unit: .kcal, calendar: calendar)
    }

    @Test func readsPlanWordsAndHealthTitles() {
        #expect(DayCoachActivity("Weights") == .strength)
        #expect(DayCoachActivity("Functional Strength") == .strength)
        #expect(DayCoachActivity("Easy 5 km run") == .run)
        #expect(DayCoachActivity("Badminton") == .badminton)
        #expect(DayCoachActivity("Yoga") == .other)
    }

    @Test func morningGivesThePlanAndTargets() {
        let message = morning(23, snapshot(sleep: 7.25))
        #expect(message.title == "Today: Badminton + Weights")
        #expect(message.body == "You slept 7 h 15 min. Good to go. Food today: 2300 kcal, 150 g protein.")
    }

    @Test func morningEasesOffAfterBadSleep() {
        #expect(morning(23, snapshot(sleep: 5.5)).body.hasPrefix("You slept 5 h 30 min, so keep it light."))
        #expect(morning(23, snapshot(sleep: 4)).title == "Take it easy today")
    }

    @Test func morningRestsOnPlannedRestDaysAndLongStreaks() {
        #expect(morning(27, snapshot()).title == "Rest day")
        let six = snapshot((17...22).map { workout("Badminton", $0) })
        #expect(morning(23, six).body.hasPrefix("You trained 6 days in a row."))
        let five = snapshot((18...22).map { workout("Badminton", $0) })
        #expect(morning(23, five).title == "Today: Badminton + Weights")
    }

    @Test func morningMovesMissedWeightsOnlyOnceTheDayIsOver() {
        let badmintonOnly = snapshot([workout("Badminton", 23)], on: 22)
        #expect(morning(24, badmintonOnly).body.hasPrefix("You missed weights yesterday."))
        #expect(!morning(24, badmintonOnly, writtenOn: 23).body.contains("missed"))
        #expect(!morning(24, snapshot([workout("Functional Strength", 23)], on: 22)).body.contains("missed"))
        #expect(!morning(24, snapshot(on: 22)).body.contains("missed"))
    }

    @Test func eveningNamesWhatIsLeft() {
        let value = snapshot([workout("Badminton", 23)], eaten: 1_600, protein: 90)
        let message = DayCoach.evening(day: date(23, 20), week: week, snapshot: value, unit: .kcal, calendar: calendar)
        #expect(message.title == "Still pending: Weights")
        #expect(message.body == "700 kcal left. You still need 60 g protein.")
    }

    @Test func eveningHandlesDoneOverAndUnlogged() {
        let both = [workout("Badminton", 23), workout("Functional Strength", 23, minutes: 40)]
        let over = DayCoach.evening(day: date(23, 20), week: week, snapshot: snapshot(both, eaten: 2_600, protein: 150), unit: .kcal, calendar: calendar)
        #expect(over.title == "Training done")
        #expect(over.body == "Badminton 60 min, Functional Strength 40 min. You are 300 kcal over. Take a walk and eat normally tomorrow.")
        let empty = DayCoach.evening(day: date(23, 20), week: week, snapshot: snapshot(both), unit: .kcal, calendar: calendar)
        #expect(empty.body.hasSuffix("No food logged today. Tell me what you ate."))
    }

    @Test func energyFollowsTheUsersUnit() {
        let value = snapshot([workout("Badminton", 23)], eaten: 1_300, protein: 150)
        let message = DayCoach.evening(day: date(23, 20), week: week, snapshot: value, unit: .kj, calendar: calendar)
        #expect(message.body == "4184 kJ left.")
    }

    @Test func coachContextListsWatchWorkoutsAndSleep() {
        let lines = DayCoach.contextLines(now: date(23, 20), week: week, snapshot: snapshot([workout("Badminton", 23)], sleep: 7), calendar: calendar)
        #expect(lines.contains("- Planned today: Badminton, Weights"))
        #expect(lines.contains("- Slept last night: 7.0 h"))
        #expect(lines.contains("- Wed 2026-12-23: Badminton, 60 min, 400 kcal"))
        #expect(DayCoach.contextLines(now: date(23), week: DayCoachWeek(), snapshot: DayCoachSnapshot(), calendar: calendar).isEmpty)
    }

    @Test func sleepFromTwoDevicesCountsOnce() {
        let a = DateInterval(start: date(23, 0), end: date(23, 6))
        let b = DateInterval(start: date(23, 1), end: date(23, 7))
        #expect(DayCoach.mergedHours([b, a]) == 7)
    }
}
