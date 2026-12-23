import Foundation
import HealthKit
import UserNotifications

/// Keeps the day coach's facts fresh and its two notifications up to date.
/// Apple Health wakes the app when the watch adds sleep or a workout, so the
/// messages change without the app being opened. iOS delays this while the
/// iPhone is locked, because Health data cannot be read then.
final class DayCoachService {
    static let shared = DayCoachService()

    static let morningEnabledKey = "dayCoach.morningEnabled"
    static let morningHourKey = "dayCoach.morningHour"
    static let morningMinuteKey = "dayCoach.morningMinute"
    static let eveningEnabledKey = "dayCoach.eveningEnabled"
    static let eveningHourKey = "dayCoach.eveningHour"
    static let eveningMinuteKey = "dayCoach.eveningMinute"

    /// Mornings planned ahead, so a message still comes if Health never wakes the app.
    private static let morningsAhead = 3
    private static var identifiers: [String] {
        (0..<morningsAhead).map { "daycoach.morning.\($0)" } + ["daycoach.evening"]
    }

    private let healthStore = HKHealthStore()
    private let defaults = UserDefaults.standard
    private var observers: [HKObserverQuery] = []

    private var healthEnabled: Bool {
        HKHealthStore.isHealthDataAvailable() && defaults.bool(forKey: "healthKitEnabled")
    }

    /// Call at every launch, including the ones Health starts in the background.
    func start() {
        guard healthEnabled, observers.isEmpty else { return }
        let types: [HKSampleType] = [HKObjectType.workoutType(), HKCategoryType(.sleepAnalysis)]
        for type in types {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, completion, _ in
                Task { @MainActor in
                    await DayCoachService.shared.refreshFromHealth()
                    completion()
                }
            }
            healthStore.execute(query)
            observers.append(query)
            healthStore.enableBackgroundDelivery(for: type, frequency: .immediate) { _, _ in }
        }
    }

    func refreshFromHealth() async {
        guard healthEnabled else { return reschedule() }
        let now = Date()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        // Each read fails while the iPhone is locked; then the last known value stays.
        let workouts = await recentWorkouts(now: now, calendar: calendar)
        let sleep = await lastNight(today: today, now: now, calendar: calendar)
        let active = await activeCalories(from: today, to: now)

        var snapshot = DayCoachSnapshot.load(from: defaults)
        if let workouts { snapshot.workouts = workouts }
        if let sleep, sleep > 0 { snapshot.sleepHours = sleep; snapshot.sleepDay = today }
        if let active { snapshot.activeCalories = active; snapshot.activeDay = today }
        snapshot.save(to: defaults)
        reschedule()
    }

    func updateFood(eaten: Int, protein: Int, calorieGoal: Int, proteinGoal: Int) {
        var snapshot = DayCoachSnapshot.load(from: defaults)
        snapshot.eaten = eaten
        snapshot.protein = protein
        snapshot.foodDay = Date()
        snapshot.calorieGoal = calorieGoal
        snapshot.proteinGoal = proteinGoal
        snapshot.save(to: defaults)
        reschedule()
    }

    func reschedule(now: Date = Date()) {
        let week = DayCoachWeek.load(from: defaults)
        guard defaults.bool(forKey: "notificationsEnabled"), !week.isEmpty else {
            PendingNotificationRequests.remove(Self.identifiers)
            return
        }
        let snapshot = DayCoachSnapshot.load(from: defaults)
        let calendar = Calendar.current
        var requests: [UNNotificationRequest] = []

        if defaults.object(forKey: Self.morningEnabledKey) as? Bool ?? true {
            let hour = defaults.object(forKey: Self.morningHourKey) as? Int ?? 7
            let minute = defaults.object(forKey: Self.morningMinuteKey) as? Int ?? 0
            for offset in 0..<Self.morningsAhead {
                guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                      let fire = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day), fire > now else { continue }
                let message = DayCoach.morning(day: day, now: now, week: week, snapshot: snapshot, calendar: calendar)
                requests.append(Self.request("daycoach.morning.\(offset)", message, at: fire, calendar: calendar))
            }
        }
        // Only today's: tomorrow evening's facts do not exist yet.
        if defaults.object(forKey: Self.eveningEnabledKey) as? Bool ?? true,
           let fire = calendar.date(
               bySettingHour: defaults.object(forKey: Self.eveningHourKey) as? Int ?? 20,
               minute: defaults.object(forKey: Self.eveningMinuteKey) as? Int ?? 30, second: 0, of: now
           ), fire > now {
            let message = DayCoach.evening(day: now, week: week, snapshot: snapshot, calendar: calendar)
            requests.append(Self.request("daycoach.evening", message, at: fire, calendar: calendar))
        }
        PendingNotificationRequests.replace(Self.identifiers, with: requests)
    }

    private static func request(_ id: String, _ message: DayCoachMessage, at date: Date, calendar: Calendar) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.sound = .default
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
    }

    // MARK: - Apple Health

    private func recentWorkouts(now: Date, calendar: Calendar) async -> [DayCoachWorkout]? {
        let start = calendar.date(byAdding: .day, value: -8, to: calendar.startOfDay(for: now)) ?? now
        guard let samples = await fetchSamples(HKObjectType.workoutType(), from: start, to: now) else { return nil }
        let imported = samples.compactMap { $0 as? HKWorkout }.compactMap { ImportedHealthWorkout.from($0, calendar: calendar) }
        return ImportedHealthWorkoutStore.withoutDuplicates(imported).map {
            DayCoachWorkout(title: $0.activityTitle, start: $0.startedAt, minutes: $0.durationMinutes, calories: $0.totalEnergyBurned)
        }
    }

    /// Time asleep between 6 PM yesterday and noon today.
    private func lastNight(today: Date, now: Date, calendar: Calendar) async -> Double? {
        guard let from = calendar.date(byAdding: .hour, value: -6, to: today),
              let noon = calendar.date(byAdding: .hour, value: 12, to: today) else { return nil }
        let to = min(now, noon)
        guard let samples = await fetchSamples(HKCategoryType(.sleepAnalysis), from: from, to: to) else { return nil }
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        let intervals = samples.compactMap { $0 as? HKCategorySample }
            .filter { asleep.contains($0.value) }
            .map { DateInterval(start: $0.startDate, end: $0.endDate) }
        return DayCoach.mergedHours(intervals)
    }

    private func activeCalories(from start: Date, to end: Date) async -> Int? {
        await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: HKQuantityType(.activeEnergyBurned),
                quantitySamplePredicate: HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate),
                options: .cumulativeSum
            ) { _, statistics, _ in
                let value = statistics?.sumQuantity()?.doubleValue(for: .kilocalorie())
                continuation.resume(returning: value.map { Int($0.rounded()) })
            }
            healthStore.execute(query)
        }
    }

    private func fetchSamples(_ type: HKSampleType, from start: Date, to end: Date) async -> [HKSample]? {
        await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: HKQuery.predicateForSamples(withStart: start, end: end, options: []),
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, results, error in
                continuation.resume(returning: error == nil ? results : nil)
            }
            healthStore.execute(query)
        }
    }
}
