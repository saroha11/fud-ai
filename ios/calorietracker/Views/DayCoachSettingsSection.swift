import SwiftUI

/// Settings → Workout: the user's normal week, and when the coach speaks.
struct DayCoachSettingsSection: View {
    @State private var week = DayCoachWeek.load()
    @AppStorage(DayCoachService.morningEnabledKey) private var morningEnabled = true
    @AppStorage(DayCoachService.morningHourKey) private var morningHour = 7
    @AppStorage(DayCoachService.morningMinuteKey) private var morningMinute = 0
    @AppStorage(DayCoachService.eveningEnabledKey) private var eveningEnabled = true
    @AppStorage(DayCoachService.eveningHourKey) private var eveningHour = 20
    @AppStorage(DayCoachService.eveningMinuteKey) private var eveningMinute = 30

    /// Monday first.
    private let weekdays = [2, 3, 4, 5, 6, 7, 1]
    private var schedule: [Int] { [morningEnabled ? 1 : 0, morningHour, morningMinute, eveningEnabled ? 1 : 0, eveningHour, eveningMinute] }

    var body: some View {
        Section {
            ForEach(weekdays, id: \.self) { day in
                HStack {
                    Text(Calendar.current.shortWeekdaySymbols[day - 1])
                        .frame(width: 52, alignment: .leading)
                    TextField(String(localized: "Rest", table: "DayCoach"), text: Binding(
                        get: { week.days[day] ?? "" },
                        set: { week.days[day] = $0 }
                    ))
                    .multilineTextAlignment(.trailing)
                }
            }
        } header: {
            Text("My Week", tableName: "DayCoach")
        } footer: {
            Text("Separate activities with commas, such as Badminton, Weights. Leave a day empty to rest.", tableName: "DayCoach")
        }
        .listRowBackground(AppColors.appCard)
        .onChange(of: week) { _, newValue in
            newValue.save()
            DayCoachService.shared.reschedule()
        }

        Section {
            NotificationTimeRow(label: String(localized: "Morning Plan", table: "DayCoach"), icon: "sunrise.fill", isEnabled: $morningEnabled, hour: $morningHour, minute: $morningMinute)
            NotificationTimeRow(label: String(localized: "Evening Check", table: "DayCoach"), icon: "moon.stars.fill", isEnabled: $eveningEnabled, hour: $eveningHour, minute: $eveningMinute)
        } header: {
            Text("Day Coach", tableName: "DayCoach")
        } footer: {
            Text("Uses your week, Apple Watch workouts, sleep and food log. Needs Apple Health and Notifications.", tableName: "DayCoach")
        }
        .listRowBackground(AppColors.appCard)
        .onChange(of: schedule) { _, _ in DayCoachService.shared.reschedule() }
    }
}
