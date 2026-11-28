struct CalendarSettings: Equatable {
    var includeEvents = true
    var includeAllDayEvents = true
    var includeReminders = true
    var selectedEventCalendarIDs: Set<String> = []
    var selectedReminderCalendarIDs: Set<String> = []
    var calendarAlertRules: [CalendarAlertRule] = []
}
